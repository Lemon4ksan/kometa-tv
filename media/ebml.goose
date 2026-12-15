// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

const EBML_MAX_ID_BYTES:   i64    = 4;
const EBML_MAX_SIZE_BYTES: i64    = 8;
const EBML_MAX_I64_U64:    u64    = 9_223_372_036_854_775_807;
const EBML_ALL_ONES_U64:   u64    = 0xFFFF_FFFF_FFFF_FFFF;
const EBML_POW2_POS:       f64[6] = [2.0, 4.0, 16.0, 256.0, 65536.0, 4294967296.0];
const EBML_POW2_NEG:       f64[6] = [0.5, 0.25, 0.0625, 1.0 / 256.0, 1.0 / 65536.0, 1.0 / 4294967296.0];
const EBML_POW2_P64:       f64    = 4294967296.0 * 4294967296.0;
const EBML_POW2_N64:       f64    = 1.0 / (4294967296.0 * 4294967296.0);

// Decoded EBML element header spanning `[payload_start, payload_end)` in source bytes.
struct EbmlElement {
    id:            u32  = 0,
    hdr_start:     i64  = 0,
    payload_start: i64  = 0,
    payload_end:   i64  = 0,
    unknown_size:  bool = false,
}

fn ebml_vint_width(b: u8) -> i64 {
    if b == 0 { return 0; }
    let bu: u64 = b;
    return clz(bu) - 55;
}

fn ebml_be_u64(sub: const u8[:]) -> u64 {
    var acc = 0 as u64;
    for b in sub {
        let bv: u64 = b;
        acc = (acc << 8) | bv;
    }
    return acc;
}

// Reads an EBML VINT element ID (`1..max_width` bytes, keeping the width marker bit).
fn ebml_read_vint_id(
    buf:       const u8[:],
    pos:       i64,
    end:       i64,
    max_width: i64,
    trunc_st:  DemuxStatus,
) -> u32, i64, DemuxStatus {
    guard pos >= 0 && end >= pos && end <= buf.len else { return 0, pos, DemuxStatus.Corrupted; }
    if pos == end { return 0, pos, DemuxStatus.End; }

    let w = ebml_vint_width(buf[pos]);
    guard w >= 1 && w <= max_width && w <= EBML_MAX_ID_BYTES else { return 0, pos, DemuxStatus.InvalidHeader; }

    let end_p = pos + w;
    guard end - pos >= w && end_p >= pos && end_p <= buf.len else { return 0, pos, trunc_st; }

    let val = ebml_be_u64(buf[pos..end_p]) as! u32;
    let marker:    u32 = (1 as u32) << ((7 * w) as! u32);
    let data_mask: u32 = marker - 1;
    let data_bits = val & data_mask;
    guard (data_bits != 0 || val == 0x80) && data_bits != data_mask else { return 0, pos, DemuxStatus.InvalidHeader; }
    return val, end_p, DemuxStatus.Ok;
}

// Reads an EBML VINT unsigned size (`1..max_width` bytes), stripping the width marker bit.
fn ebml_read_vint_size(
    buf:       const u8[:],
    pos:       i64,
    end:       i64,
    max_width: i64,
    trunc_st:  DemuxStatus,
) -> u64, bool, i64, DemuxStatus {
    guard pos >= 0 && end >= pos && end <= buf.len else { return 0, false, pos, DemuxStatus.Corrupted; }
    guard pos < end else { return 0, false, pos, trunc_st; }

    let w = ebml_vint_width(buf[pos]);
    guard w >= 1 && w <= max_width && w <= EBML_MAX_SIZE_BYTES else {
        return 0, false, pos, DemuxStatus.InvalidHeader;
    }

    let end_p = pos + w;
    guard end - pos >= w && end_p >= pos && end_p <= buf.len else { return 0, false, pos, trunc_st; }

    let raw = ebml_be_u64(buf[pos..end_p]);
    let mask: u64 = ((1 as u64) << ((7 * w) as! u32)) - 1;
    let val = raw & mask;
    return val, val == mask, end_p, DemuxStatus.Ok;
}

// Reads a variable-width signed VINT (used for EBML block/lacing deltas).
fn ebml_read_vint_signed(buf: const u8[:], pos: i64, end: i64) -> i64, i64, bool {
    let val, unknown, nxt, st = ebml_read_vint_size(buf, pos, end, EBML_MAX_SIZE_BYTES, DemuxStatus.NeedMoreInput);
    guard st.ok() && !unknown else { return 0, pos, false; }
    let w = nxt - pos;
    let bias:  u64 = ((1 as u64) << ((7 * w - 1) as! u32)) - 1;
    let delta: i64 = (val as! i64) - (bias as! i64);
    return delta, nxt, true;
}

// Reads an unsigned big-endian integer from `[start, end)`.
fn ebml_read_uint(buf: const u8[:], start: i64, end: i64) -> u64, bool {
    guard start >= 0 && end >= start && end <= buf.len && end - start <= 8 else { return 0, false; }
    return ebml_be_u64(buf[start..end]), true;
}

// Reads a two's-complement signed big-endian integer from `[start, end)`.
fn ebml_read_sint(buf: const u8[:], start: i64, end: i64) -> i64, bool {
    guard start >= 0 && end >= start && end <= buf.len && end - start <= 8 else { return 0, false; }
    if start == end { return 0, true; }
    var val = if (buf[start] & 0x80) != 0 { EBML_ALL_ONES_U64 } else { 0 as u64 };
    for b in buf[start..end] {
        let bv: u64 = b;
        val = (val << 8) | bv;
    }
    return val as! i64, true;
}

fn ebml_scale_pow2_f64(x: f64, exp: i32) -> f64 {
    if exp == 0 { return x; }
    let pos = exp > 0;
    let step64 = if pos { EBML_POW2_P64 } else { EBML_POW2_N64 };
    var e = if pos { exp } else { -exp };
    var val = x;
    while e >= 64 {
        val *= step64;
        e -= 64;
    }
    for bit in 6 {
        if (e & 1) != 0 {
            val *= if pos { EBML_POW2_POS[bit] } else { EBML_POW2_NEG[bit] };
        }
        e >>= 1;
    }
    return val;
}

fn ebml_decode_ieee(raw: u64, frac_bits: u32, exp_bits: u32, exp_bias: i32) -> f64, bool {
    let exp_mask_u: u64 = ((1 as u64) << exp_bits) - 1;
    let exp_mask:   i32 = exp_mask_u as! i32;
    let sign = (raw >> (frac_bits + exp_bits)) & 1;
    let exp_raw: i32 = ((raw >> frac_bits) & exp_mask_u) as! i32;
    let frac = raw & (((1 as u64) << frac_bits) - 1);
    guard exp_raw != exp_mask else { return 0.0, false; }

    let fb_i = frac_bits as! i32;
    var mag: f64 = 0.0;
    if exp_raw == 0 {
        if frac == 0 { return 0.0, true; }
        mag = ebml_scale_pow2_f64(frac, 1 - exp_bias - fb_i);
    } else {
        let mant: u64 = ((1 as u64) << frac_bits) | frac;
        mag = ebml_scale_pow2_f64(mant, exp_raw - exp_bias - fb_i);
    }
    return if sign != 0 { -mag } else { mag }, true;
}

// Reads a big-endian IEEE-754 float (0, 4, or 8 bytes) from `[start, end)`, rejecting NaN/Inf.
fn ebml_read_float(buf: const u8[:], start: i64, end: i64) -> f64, bool {
    let raw, ok = ebml_read_uint(buf, start, end);
    guard ok else { return 0.0, false; }
    let n = end - start;
    if n == 0 { return 0.0, true; }
    if n == 4 { return ebml_decode_ieee(raw, 23, 8, 127); }
    if n == 8 { return ebml_decode_ieee(raw, 52, 11, 1023); }
    return 0.0, false;
}

// Strips trailing NUL padding bytes from an EBML ASCII string slice.
fn ebml_trim_nul(s: const u8[:]) -> const u8[:] {
    var end = s.len;
    while end > 0 && end <= s.len && s[end - 1] == 0 { end -= 1; }
    return s[0..end];
}

// Peeks an EBML element header at `pos` without requiring the full payload to fit in `[pos, container_end)`.
// Returns `(elem, declared_end, status)`. For bounded payloads beyond `container_end`, `status` is `Ok`.
fn ebml_peek_header(
    buf:             const u8[:],
    pos:             i64,
    container_end:   i64,
    allow_eof_trunc: bool,
    max_id_len:      i64 = 4,
    max_size_len:    i64 = 8,
) -> EbmlElement, i64, DemuxStatus {
    let trunc_st = if allow_eof_trunc { DemuxStatus.NeedMoreInput } else { DemuxStatus.Corrupted };
    guard pos >= 0 && container_end >= pos && container_end <= buf.len else {
        return EbmlElement { .. }, pos, DemuxStatus.Corrupted;
    }
    if pos == container_end { return EbmlElement { .. }, pos, DemuxStatus.End; }

    let id, sz_pos, st_id = ebml_read_vint_id(buf, pos, container_end, max_id_len, trunc_st);
    guard st_id.ok() else { return EbmlElement { .. }, pos, st_id; }

    let size, is_unknown, pay_start, st_sz = ebml_read_vint_size(
        buf, sz_pos, container_end, max_size_len, trunc_st,
    );
    guard st_sz.ok() else { return EbmlElement { .. }, pos, st_sz; }

    var decl_end = container_end;
    if !is_unknown {
        guard size <= EBML_MAX_I64_U64 else { return EbmlElement { .. }, pos, DemuxStatus.Corrupted; }
        let sz_i: i64 = size as! i64;
        guard sz_i <= EBML_MAX_I64_U64 as! i64 - pay_start else { return EbmlElement { .. }, pos, DemuxStatus.Corrupted; }
        decl_end = pay_start + sz_i;
    }
    let elem = EbmlElement {
        id:            id,
        hdr_start:     pos,
        payload_start: pay_start,
        payload_end:   if decl_end < container_end { decl_end } else { container_end },
        unknown_size:  is_unknown,
    };
    return elem, decl_end, DemuxStatus.Ok;
}

// Reads the next EBML element inside `[pos, container_end)`, requiring payload bounds when sized.
fn ebml_next_element(
    buf:             const u8[:],
    pos:             i64,
    container_end:   i64,
    allow_eof_trunc: bool,
    max_id_len:      i64 = 4,
    max_size_len:    i64 = 8,
) -> EbmlElement, DemuxStatus {
    let trunc_st = if allow_eof_trunc { DemuxStatus.NeedMoreInput } else { DemuxStatus.Corrupted };
    var el, decl_end, st = ebml_peek_header(buf, pos, container_end, allow_eof_trunc, max_id_len, max_size_len);
    guard st.ok() else { return EbmlElement { .. }, st; }
    if el.unknown_size {
        guard allow_eof_trunc else { return EbmlElement { .. }, DemuxStatus.InvalidHeader; }
        return el, DemuxStatus.Ok;
    }
    if decl_end > container_end { return EbmlElement { .. }, trunc_st; }
    el.payload_end = decl_end;
    return el, DemuxStatus.Ok;
}
