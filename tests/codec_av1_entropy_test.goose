// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 entropy tests ok

import kometa_video from "..";

fn test_bitreader_primitives() {
    // 0b0101_0010 = 0x52 -> uvlc: 0 then 1 then 0 -> 1+0 = 1; next bit 1 -> uvlc 0; ...
    const DATA: u8[6] = [0x52, 0x80, 0x34, 0x12, 0x85, 0x03];
    var br = kometa_video::Av1BitReader { .. };
    kometa_video::av1_br_init(br);
    assert(kometa_video::av1_br_read_uvlc(br, DATA[..]) == 1); // bits: 01 0 -> 01=1+0=1, consumes 3 bits (010)
    assert(kometa_video::av1_br_read_bit(br, DATA[..]) == 1);
    assert(kometa_video::av1_br_read_su(br, DATA[..], 4) == 2); // remaining nibble of 0x52 = 0010 => 2
    assert(kometa_video::av1_br_read_su(br, DATA[..], 4) == -8); // top nibble of 0x80 = 1000 => -8
    assert(kometa_video::av1_br_read_ns(br, DATA[..], 5) == 0);  // bottom 4 bits of 0x80 = 0000 -> v=0 < 3 => 0 (2 bits)
    assert(kometa_video::av1_br_read_bits(br, DATA[..], 2) == 0);
    assert(kometa_video::av1_br_read_le(br, DATA[..], 2) == 0x1234);

    var pos: i64 = 4;
    let leb, ok_leb = kometa_video::av1_read_leb128(DATA[..], pos);
    assert(ok_leb && pos == 6 && leb == (5 | (3 << 7)));

    const TRAIL_OK: u8[2] = [0x80, 0x00];
    kometa_video::av1_br_init(br);
    assert(kometa_video::av1_br_trailing_bits(br, TRAIL_OK[..], 16));
    const TRAIL_BAD: u8[1] = [0x40];
    kometa_video::av1_br_init(br);
    assert(!kometa_video::av1_br_trailing_bits(br, TRAIL_BAD[..], 8));
}

fn test_msac_bool_and_symbol_cdf() {
    // Verify basic equi-probable bits & uniform decoding on deterministic byte pattern.
    const BUF: u8[8] = [0x00, 0xff, 0x55, 0xaa, 0x12, 0x34, 0x56, 0x78];
    var d = kometa_video::Av1MsacDecoder { .. };
    kometa_video::av1_msac_init(d, BUF[..], false);
    assert(d.rng == 0x8000);
    // dif starts with (0^0xff) in high byte -> large dif => ret=1 => equi returns 0
    assert(kometa_video::av1_msac_decode_bool_equi(d, BUF[..]) == 0);
    let u = kometa_video::av1_msac_decode_uniform(d, BUF[..], 6);
    assert(u >= 0 && u < 6);

    // Multi-symbol CDF adaptation: verify valid symbol output and counter increment.
    var cdf: u16[5] = [24576, 16384, 8192, 0, 0];
    let sym = kometa_video::av1_msac_decode_symbol_adapt(d, BUF[..], cdf[..], 3);
    assert(sym >= 0 && sym <= 3);
    assert(cdf[3] == 1);

    // Disable CDF update preserves CDF array untouched.
    var d_no = kometa_video::Av1MsacDecoder { .. };
    kometa_video::av1_msac_init(d_no, BUF[..], true);
    var cdf2: u16[3] = [16384, 8192, 5];
    let s2 = kometa_video::av1_msac_decode_symbol_adapt(d_no, BUF[..], cdf2[..], 2);
    assert(s2 >= 0 && s2 <= 2);
    assert(cdf2[2] == 5);
}

fn main() {
    test_bitreader_primitives();
    test_msac_bool_and_symbol_cdf();
    print("codec av1 entropy tests ok\n");
}
