// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 9.2 Context-Adaptive Variable-Length Coding (CAVLC)
// entropy decoder for transform coefficient levels and neighbor nC derivation.
namespace kometa_video;

// Decodes one VLC entry from `table` packed as `(val << 24) | (len << 16) | code`.
// Handles short remaining RBSP tails cleanly without false prefix matches.
fn h264_read_vlc(br: H264BitReader&, rbsp: const u8[:], table: const u32[:], max_bits: i32) -> u32, bool {
    guard max_bits >= 1 && max_bits <= 16 else { return 0, false; }
    let avail = h264_br_bits_left(br, rbsp);
    guard avail > 0 else {
        br.overread = true;
        return 0, false;
    }
    let mb64: i64 = max_bits;
    let want: i32 = if avail < mb64 { avail as! i32 } else { max_bits };

    let saved_pos = br.bit_pos;
    let saved_over = br.overread;
    let raw = h264_br_read_bits(br, rbsp, want);
    br.bit_pos = saved_pos;
    br.overread = saved_over;
    let top = raw << (max_bits - want);

    for entry in table {
        let bit_len = ((entry >> 16) & 0xFF) as! i32;
        if bit_len >= 1 && bit_len <= want {
            let code = entry & 0xFFFF;
            if (top >> (max_bits - bit_len)) == code {
                let step: i64 = bit_len;
                br.bit_pos = saved_pos + step;
                return entry >> 24, true;
            }
        }
    }
    br.overread = true;
    return 0, false;
}

// Counts leading zero bits before a terminating `1` bit (`max_zeros` safety cap).
fn h264_read_leading_zeros(br: H264BitReader&, rbsp: const u8[:], max_zeros: i32, out_zeros: i32&) -> bool {
    out_zeros = 0;
    var count: i32 = 0;
    while count <= max_zeros {
        let bit = h264_br_read_bit(br, rbsp);
        if br.overread { return false; }
        if bit != 0 {
            out_zeros = count;
            return true;
        }
        count += 1;
    }
    br.overread = true;
    return false;
}

// Decodes `coeff_token` according to `nC` (Table 9-5), returning `(total_coeff, trailing_ones, ok)`.
fn h264_read_coeff_token(br: H264BitReader&, rbsp: const u8[:], nc: i32) -> i32, i32, bool {
    var ct_val: u32  = 0;
    var ok:     bool = false;
    if nc < 0 {
        ct_val, ok = h264_read_vlc(br, rbsp, H264_CT_VLC_CHROMA_DC[..], 8);
    } else if nc < 2 {
        ct_val, ok = h264_read_vlc(br, rbsp, H264_CT_VLC_0[..], 16);
    } else if nc < 4 {
        ct_val, ok = h264_read_vlc(br, rbsp, H264_CT_VLC_1[..], 14);
    } else if nc < 8 {
        ct_val, ok = h264_read_vlc(br, rbsp, H264_CT_VLC_2[..], 10);
    } else {
        let v6 = h264_br_read_bits(br, rbsp, 6);
        if br.overread { return 0, 0, false; }
        if v6 == 3 {
            return 0, 0, true;
        }
        let tc6 = ((v6 >> 2) + 1) as! i32;
        let t16 = (v6 & 3) as! i32;
        return tc6, t16, true;
    }
    if !ok { return 0, 0, false; }
    let tc = (ct_val >> 2) as! i32;
    let t1 = (ct_val & 3) as! i32;
    return tc, t1, true;
}

fn h264_decode_level_suffix_sz(prefix: i32, suffix_len: i32) -> i32 {
    if prefix == 14 && suffix_len == 0 { return 4; }
    if prefix >= 15 { return prefix - 3; }
    return suffix_len;
}

fn h264_decode_level_value(prefix: i32, suffix_u: u32, suffix_len: i32, add_two: bool) -> i32, bool {
    let lp_clamp: i32 = if prefix < 15 { prefix } else { 15 };
    let suf64:    i64 = suffix_u;
    var code: i64 = (lp_clamp << suffix_len) + suf64;
    if prefix >= 15 && suffix_len == 0 { code += 15; }
    if prefix >= 16 { code += (1 << (prefix - 3)) - 4096; }
    if add_two { code += 2; }
    let val = if (code & 1) == 0 { (code + 2) >> 1 } else { (-code - 1) >> 1 };
    if val < -32768 || val > 32767 { return 0, false; }
    return val as! i32, true;
}

fn h264_bump_suffix_len(val: i32, suffix_len: i32) -> i32 {
    let next_sl = if suffix_len == 0 { 1 } else { suffix_len };
    let abs_v = if val < 0 { -val } else { val };
    if abs_v > (3 << (next_sl - 1)) && next_sl < 6 { return next_sl + 1; }
    return next_sl;
}

fn h264_read_one_level(
    br:           H264BitReader&,
    rbsp:         const u8[:],
    first_non_t1: bool,
    t1:           i32,
    suffix_len:   i32&,
) -> i32, bool {
    var prefix: i32 = 0;
    if !h264_read_leading_zeros(br, rbsp, 28, prefix) { return 0, false; }
    let suffix_sz = h264_decode_level_suffix_sz(prefix, suffix_len);
    if suffix_sz > 25 { return 0, false; }
    let suffix_u = if suffix_sz > 0 { h264_br_read_bits(br, rbsp, suffix_sz) } else { 0 };
    if br.overread { return 0, false; }

    let v32, ok = h264_decode_level_value(prefix, suffix_u, suffix_len, first_non_t1 && t1 < 3);
    if !ok { return 0, false; }
    suffix_len = h264_bump_suffix_len(v32, suffix_len);
    return v32, true;
}

// Decodes `TotalCoeff` transform coefficient magnitudes in reverse scan order (Section 9.2.2).
fn h264_read_cavlc_levels(
    br:         H264BitReader&,
    rbsp:       const u8[:],
    tc:         i32,
    t1:         i32,
    level_vals: i32[:],
) -> bool {
    guard tc >= 1 && tc <= 16 && t1 >= 0 && t1 <= 3 && t1 <= tc && level_vals.len >= 16 else { return false; }
    for i in 0..t1 {
        let s = h264_br_read_bit(br, rbsp);
        if br.overread { return false; }
        level_vals[i] = if s == 0 { 1 } else { -1 };
    }

    var suffix_len: i32 = if tc > 10 && t1 < 3 { 1 } else { 0 };
    for i in t1..tc {
        let v, ok = h264_read_one_level(br, rbsp, i == t1, t1, suffix_len);
        if !ok { return false; }
        level_vals[i] = v;
    }
    return true;
}

fn h264_read_total_zeros(br: H264BitReader&, rbsp: const u8[:], tc: i32, max_coeff: i32, out_tz: i32&) -> bool {
    out_tz = 0;
    if tc >= max_coeff { return true; }
    guard tc >= 1 && tc < max_coeff else { return false; }
    var v:  u32  = 0;
    var ok: bool = false;
    if max_coeff == 4 {
        let s: i64 = H264_TZ2_OFF[tc - 1];
        let e: i64 = H264_TZ2_OFF[tc];
        guard s >= 0 && s <= e && e <= H264_TZ2_VLC.len else { return false; }
        v, ok = h264_read_vlc(br, rbsp, H264_TZ2_VLC[s..e], 3);
    } else {
        guard tc <= 15 else { return false; }
        let s: i64 = H264_TZ4_OFF[tc - 1];
        let e: i64 = H264_TZ4_OFF[tc];
        guard s >= 0 && s <= e && e <= H264_TZ4_VLC.len else { return false; }
        v, ok = h264_read_vlc(br, rbsp, H264_TZ4_VLC[s..e], 9);
    }
    if !ok { return false; }
    let tz = v as! i32;
    guard tz >= 0 && tz <= max_coeff - tc else { return false; }
    out_tz = tz;
    return true;
}

fn h264_read_run_before(br: H264BitReader&, rbsp: const u8[:], zeros_left: i32, out_run: i32&) -> bool {
    out_run = 0;
    if zeros_left <= 0 { return true; }
    if zeros_left <= 6 {
        let s: i64 = H264_RUN_OFF[zeros_left - 1];
        let e: i64 = H264_RUN_OFF[zeros_left];
        guard s >= 0 && s <= e && e <= H264_RUN_VLC.len else { return false; }
        let v, ok = h264_read_vlc(br, rbsp, H264_RUN_VLC[s..e], 3);
        if !ok { return false; }
        let r = v as! i32;
        if r > zeros_left { return false; }
        out_run = r;
        return true;
    }
    let p3 = h264_br_read_bits(br, rbsp, 3);
    if br.overread { return false; }
    if p3 > 0 {
        out_run = 7 - (p3 as! i32);
        return out_run <= zeros_left;
    }
    var extra: i32 = 0;
    if !h264_read_leading_zeros(br, rbsp, 10, extra) { return false; }
    let r = 7 + extra;
    if r > zeros_left { return false; }
    out_run = r;
    return true;
}

fn h264_read_cavlc_runs(
    br:         H264BitReader&,
    rbsp:       const u8[:],
    tc:         i32,
    zeros_left: i32,
    runs:       i32[:],
) -> bool {
    guard tc >= 1 && tc <= 16 && runs.len >= 16 else { return false; }
    var zl = zeros_left;
    for i in 0..(tc - 1) {
        var r: i32 = 0;
        if !h264_read_run_before(br, rbsp, zl, r) { return false; }
        runs[i] = r;
        zl -= r;
    }
    runs[tc - 1] = zl;
    return true;
}

fn h264_place_cavlc_coeffs(
    tc:         i32,
    runs:       const i32[:],
    level_vals: const i32[:],
    out_scan:   i16[:],
    max_coeff:  i32,
) -> bool {
    let mc64: i64 = max_coeff;
    guard tc >= 1 && tc <= 16 && runs.len >= 16 && level_vals.len >= 16 && out_scan.len >= mc64 else {
        return false;
    }
    var coeff_num: i32 = -1;
    for j in 0..tc {
        let idx = (tc - 1 - j) as! i64;
        guard idx >= 0 && idx < 16 else { return false; }
        coeff_num += runs[idx] + 1;
        if coeff_num < 0 || coeff_num >= max_coeff { return false; }
        out_scan[coeff_num] = level_vals[idx] as! i16;
    }
    return true;
}

// Decodes one complete CAVLC block (`max_coeff` = 4, 15, or 16) into `out_scan[0..max_coeff]`.
// Returns decoded `TotalCoeff` via `out_tc` and clears unused entries to 0.
fn h264_read_cavlc_block(
    br:        H264BitReader&,
    rbsp:      const u8[:],
    nc:        i32,
    max_coeff: i32,
    out_scan:  i16[:],
    out_tc:    i32&,
) -> bool {
    out_tc = 0;
    guard max_coeff == 4 || max_coeff == 15 || max_coeff == 16 else { return false; }
    let mc64: i64 = max_coeff;
    guard out_scan.len >= mc64 else { return false; }
    for k in mc64 { out_scan[k] = 0; }

    let tc, t1, ct_ok = h264_read_coeff_token(br, rbsp, nc);
    if !ct_ok || tc > max_coeff || t1 > tc || t1 > 3 { return false; }
    out_tc = tc;
    if tc == 0 { return true; }

    var level_vals: i32[16] = [0; 16];
    if !h264_read_cavlc_levels(br, rbsp, tc, t1, level_vals[..]) { return false; }

    var zeros_left: i32 = 0;
    if !h264_read_total_zeros(br, rbsp, tc, max_coeff, zeros_left) { return false; }

    var runs: i32[16] = [0; 16];
    if !h264_read_cavlc_runs(br, rbsp, tc, zeros_left, runs[..]) { return false; }
    return h264_place_cavlc_coeffs(tc, runs[..], level_vals[..], out_scan, max_coeff);
}

// Combines optional left (`avail_a`, `na`) and top (`avail_b`, `nb`) counts into CAVLC `nC`.
fn h264_combine_nc(avail_a: bool, na: i32, avail_b: bool, nb: i32) -> i32 {
    if avail_a && avail_b { return (na + nb + 1) >> 1; }
    if avail_a { return na; }
    if avail_b { return nb; }
    return 0;
}

checkfree inline fn h264_cavlc_nb_nz(
    b_local:     i64,
    mb_coord:    i64,
    nb_mb_idx:   i64,
    nb_nz_idx:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    nz_grid:     const u8[:],
    n_out:       i32&,
) -> bool {
    let avail = if b_local > 0 {
        true
    } else if mb_coord > 0 && nb_mb_idx >= 0 && nb_mb_idx < mb_slice_id.len {
        mb_slice_id[nb_mb_idx] == cur_slice
    } else {
        false
    };
    n_out = if avail && nb_nz_idx >= 0 && nb_nz_idx < nz_grid.len { nz_grid[nb_nz_idx] } else { 0 };
    return avail;
}

checkfree fn h264_cavlc_grid_nc(
    mb_x:        i64,
    mb_y:        i64,
    bx:          i64,
    by:          i64,
    mb_width:    i64,
    blocks_per:  i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    nz_grid:     const u8[:],
) -> i32 {
    guard blocks_per > 0 && mb_width > 0 && mb_x >= 0 && mb_x < mb_width && mb_y >= 0 else { return 0; }
    guard bx >= 0 && bx < blocks_per && by >= 0 && by < blocks_per else { return 0; }
    let stride = mb_width * blocks_per;
    let gx = mb_x * blocks_per + bx;
    let gy = mb_y * blocks_per + by;
    let mb_idx = mb_y * mb_width + mb_x;
    let nz_idx = gy * stride + gx;
    guard gx > 0 || mb_x == 0 else { return 0; }
    guard gy > 0 || mb_y == 0 else { return 0; }
    guard mb_idx >= 0 && mb_idx < mb_slice_id.len && nz_idx >= 0 && nz_idx < nz_grid.len else { return 0; }

    var na: i32 = 0;
    let avail_a = h264_cavlc_nb_nz(bx, mb_x, mb_idx - 1, nz_idx - 1, cur_slice, mb_slice_id, nz_grid, na);
    var nb: i32 = 0;
    let avail_b = h264_cavlc_nb_nz(
        by, mb_y, (mb_y - 1) * mb_width + mb_x, (gy - 1) * stride + gx, cur_slice, mb_slice_id, nz_grid, nb,
    );
    return h264_combine_nc(avail_a, na, avail_b, nb);
}

// Derives CAVLC `nC` for a luma 4x4 block at MB `(mb_x, mb_y)` and local coords `(bx, by)` (0..3).
fn h264_cavlc_luma_nc(
    mb_x:        i64,
    mb_y:        i64,
    bx:          i64,
    by:          i64,
    mb_width:    i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    nz_luma:     const u8[:],
) -> i32 {
    return h264_cavlc_grid_nc(mb_x, mb_y, bx, by, mb_width, 4, cur_slice, mb_slice_id, nz_luma);
}

// Derives CAVLC `nC` for a 4:2:0 chroma AC 4x4 block at local coords `(bx, by)` in `(0..1, 0..1)`.
fn h264_cavlc_chroma_ac_nc(
    mb_x:        i64,
    mb_y:        i64,
    bx:          i64,
    by:          i64,
    mb_width:    i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    nz_chroma:   const u8[:],
) -> i32 {
    return h264_cavlc_grid_nc(mb_x, mb_y, bx, by, mb_width, 2, cur_slice, mb_slice_id, nz_chroma);
}
