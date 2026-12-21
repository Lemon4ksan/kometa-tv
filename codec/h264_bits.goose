// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

// ITU-T H.264 NAL unit types (Table 7-1).
const H264_NAL_SLICE:     u8 = 1;
const H264_NAL_DPA:       u8 = 2;
const H264_NAL_DPB:       u8 = 3;
const H264_NAL_DPC:       u8 = 4;
const H264_NAL_IDR_SLICE: u8 = 5;
const H264_NAL_SEI:       u8 = 6;
const H264_NAL_SPS:       u8 = 7;
const H264_NAL_PPS:       u8 = 8;
const H264_NAL_AUD:       u8 = 9;

// MSB-first RBSP bitstream reader with Exp-Golomb coding and `more_rbsp_data` tracking.
struct H264BitReader {
    bit_pos:      i64,
    stop_bit_pos: i64,
    overread:     bool,
}

fn h264_find_stop_bit_pos(rbsp: const u8[:]) -> i64 {
    var i = rbsp.len - 1;
    while i >= 0 {
        let b = rbsp[i];
        if b != 0 {
            var bit:  i64 = 7;
            var mask: u8  = 1;
            while bit > 0 && (b & mask) == 0 {
                mask <<= 1;
                bit -= 1;
            }
            return i * 8 + bit;
        }
        i -= 1;
    }
    return 0;
}

fn h264_br_init(br: H264BitReader&, rbsp: const u8[:]) {
    br.bit_pos = 0;
    br.stop_bit_pos = h264_find_stop_bit_pos(rbsp);
    br.overread = false;
}

fn h264_br_bits_left(br: const H264BitReader&, rbsp: const u8[:]) -> i64 {
    let rem = rbsp.len * 8 - br.bit_pos;
    return if rem > 0 { rem } else { 0 };
}

fn h264_br_more_rbsp_data(br: const H264BitReader&) -> bool {
    return !br.overread && br.bit_pos < br.stop_bit_pos;
}

fn h264_br_align(br: H264BitReader&) {
    let rem = br.bit_pos & 7;
    if rem != 0 { br.bit_pos += 8 - rem; }
}

checkfree inline fn h264_br_read_bit(br: H264BitReader&, rbsp: const u8[:]) -> u32 {
    if br.bit_pos < 0 {
        br.overread = true;
        return 0;
    }
    let byte_i = br.bit_pos >> 3;
    if byte_i < 0 || byte_i >= rbsp.len {
        br.overread = true;
        return 0;
    }
    let shift: u8 = (7 - (br.bit_pos & 7)) as! u8;
    br.bit_pos += 1;
    return (rbsp[byte_i] >> shift) & 1;
}

inline fn h264_br_read_bits(br: H264BitReader&, rbsp: const u8[:], n: i32) -> u32 {
    guard n >= 0 && n <= 32 else {
        br.overread = true;
        return 0;
    }
    var out: u32 = 0;
    for _ in n {
        out = (out << 1) | h264_br_read_bit(br, rbsp);
    }
    return out;
}

// Unsigned Exp-Golomb code `ue(v)` per ITU-T H.264 Section 9.1.
inline fn h264_br_read_ue(br: H264BitReader&, rbsp: const u8[:]) -> u32 {
    var lz: i32 = 0;
    while lz < 32 && h264_br_read_bit(br, rbsp) == 0 {
        if br.overread { return 0; }
        lz += 1;
    }
    if lz >= 32 {
        br.overread = true;
        return 0;
    }
    if lz == 0 { return 0; }
    let suffix = h264_br_read_bits(br, rbsp, lz);
    let one: u32 = 1;
    return ((one << lz) - one) + suffix;
}

// Signed Exp-Golomb code `se(v)` per ITU-T H.264 Section 9.1.1.
inline fn h264_br_read_se(br: H264BitReader&, rbsp: const u8[:]) -> i32 {
    let k = h264_br_read_ue(br, rbsp);
    if k == 0 { return 0; }
    let mag = ((k + 1) >> 1) as! i32;
    return if (k & 1) != 0 { mag } else { -mag };
}

checkfree inline fn h264_find_emul_byte(pay: const u8[:], from: i64) -> i64 {
    var i = from;
    let n = pay.len;
    while i >= 0 && i + 2 < n {
        let b2 = pay[i + 2];
        if b2 == 0 {
            i += 1;
            continue;
        }
        if b2 == 3 && pay[i] == 0 && pay[i + 1] == 0 { return i; }
        i += 3;
    }
    return -1;
}

// Unescapes NAL payload (skipping the 1-byte NAL header) into RBSP by dropping `00 00 03`.
checkfree fn h264_unescape_rbsp(nal: const u8[:], rbsp: u8[>..]&) -> u8, u8 {
    rbsp.clear();
    guard nal.len >= 1 else { return 0, 0; }
    let hdr = nal[0];
    let pay = nal[1..];
    var start: i64 = 0;
    let n = pay.len;
    while start >= 0 && start < n {
        let pos = h264_find_emul_byte(pay, start);
        if pos < 0 {
            rbsp.append(pay[start..]);
            break;
        }
        let e = pos + 2;
        if start <= e && e <= n { rbsp.append(pay[start..e]); }
        start = pos + 3;
    }
    return (hdr >> 5) & 3, hdr & 0x1F;
}

fn h264_find_start_code(src: const u8[:], from: i64) -> i64, i64 {
    let end = src.len - 2;
    guard from >= 0 && from < end else { return src.len, src.len; }
    for i in from..end {
        if src[i] != 0 || src[i + 1] != 0 { continue; }
        if src[i + 2] == 1 { return i, i + 3; }
        if i + 3 < src.len && src[i + 2] == 0 && src[i + 3] == 1 { return i, i + 4; }
    }
    return src.len, src.len;
}

// Finds the next Annex-B NAL unit span `[nal_off, nal_off + nal_len)` starting at `pos`.
fn h264_next_annexb_nal(src: const u8[:], pos: i64&) -> i64, i64, bool {
    let p = pos;
    guard p >= 0 && p <= src.len else {
        pos = src.len;
        return 0, 0, false;
    }
    let _sc, start = h264_find_start_code(src, p);
    if start >= src.len {
        pos = src.len;
        return 0, 0, false;
    }
    let next_sc, _next_start = h264_find_start_code(src, start);
    var end = next_sc;
    if next_sc < src.len {
        for _ in start..next_sc {
            let p_idx = end - 1;
            if p_idx < 0 || p_idx >= src.len || src[p_idx] != 0 { break; }
            end = p_idx;
        }
    }
    pos = next_sc;
    return start, end - start, end > start;
}

// Reads the next length-prefixed AVCC/MP4 NAL unit span `[nal_off, nal_off + nal_len)`.
fn h264_next_avcc_nal(src: const u8[:], nal_len_size: i32, pos: i64&) -> i64, i64, bool {
    let nls: i64 = nal_len_size;
    let p = pos;
    let end = p + nls;
    guard nls >= 1 && nls <= 4 && p >= 0 && p <= end && end <= src.len else {
        pos = src.len;
        return 0, 0, false;
    }
    let tail = src[p..end];
    guard tail.len >= nls else {
        pos = src.len;
        return 0, 0, false;
    }
    var sz: i64 = 0;
    for k in nls {
        let b: i64 = tail[k];
        sz = (sz << 8) | b;
    }
    let start = p + nls;
    guard sz > 0 && start + sz <= src.len else {
        pos = src.len;
        return 0, 0, false;
    }
    pos = start + sz;
    return start, sz, true;
}
