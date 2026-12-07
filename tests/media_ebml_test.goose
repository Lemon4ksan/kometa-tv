// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: media ebml tests ok

import std;
import kometa_tv from "..";

fn test_vint_and_element_parsing() {
    // EBML header (0x1A45DFA3), size 7 (0x87), DocType (0x4282) size 4 = "web" (truncated)
    const STREAM: u8[11] = [0x1A, 0x45, 0xDF, 0xA3, 0x87, 0x42, 0x82, 0x84, 'w', 'e', 'b'];
    let el, st = kometa_tv::ebml_next_element(STREAM[..], 0, STREAM.len, true);
    assert(st == kometa_tv::DemuxStatus.NeedMoreInput);

    const FULL: u8[12] = [0x1A, 0x45, 0xDF, 0xA3, 0x87, 0x42, 0x82, 0x84, 'w', 'e', 'b', 'm'];
    let top, st_top = kometa_tv::ebml_next_element(FULL[..], 0, FULL.len, true);
    assert(st_top.ok() && top.id == 0x1A45DFA3);
    assert(top.payload_start == 5 && top.payload_end == 12 && !top.unknown_size);

    let sub, st_sub = kometa_tv::ebml_next_element(FULL[..], top.payload_start, top.payload_end, false);
    assert(st_sub.ok() && sub.id == 0x4282);
    assert(FULL[sub.payload_start..sub.payload_end] == "webm");

    let _, st_end = kometa_tv::ebml_next_element(FULL[..], sub.payload_end, top.payload_end, false);
    assert(st_end == kometa_tv::DemuxStatus.End);
}

fn test_unknown_size_and_scalars() {
    // Cluster (0x1F43B675) with unknown size marker 0xFF (1 byte all-ones -> 0x7F masked)
    const UNK: u8[6] = [0x1F, 0x43, 0xB6, 0x75, 0xFF, 0x42];
    let el, st = kometa_tv::ebml_next_element(UNK[..], 0, UNK.len, true);
    assert(st.ok() && el.unknown_size);
    assert(el.payload_start == 5 && el.payload_end == UNK.len);

    // Signed VINT: 0xC0 => val=64, bias=63 -> +1; 0x40 0x00 => val=0, bias=8191 -> -8191
    const SV: u8[3] = [0xC0, 0x40, 0x00];
    let d0, p0, ok0 = kometa_tv::ebml_read_vint_signed(SV[..], 0, SV.len);
    assert(ok0 && p0 == 1 && d0 == 1);
    let d1, p1, ok1 = kometa_tv::ebml_read_vint_signed(SV[..], 1, SV.len);
    assert(ok1 && p1 == 3 && d1 == -8191);

    // Big-endian unsigned & signed int + NUL trimming
    const SCALARS: u8[6] = [0x01, 0x02, 0xFF, 0xFE, 'v', 0];
    let uval, uok = kometa_tv::ebml_read_uint(SCALARS[..], 0, 2);
    assert(uok && uval == 0x0102);
    let sval, sok = kometa_tv::ebml_read_sint(SCALARS[..], 2, 4);
    assert(sok && sval == -2);
    assert(kometa_tv::ebml_trim_nul(SCALARS[4..6]) == "v");
}

fn main() {
    test_vint_and_element_parsing();
    test_unknown_size_and_scalars();
    print("media ebml tests ok\n");
}
