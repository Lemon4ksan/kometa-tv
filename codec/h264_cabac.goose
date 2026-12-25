// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 9.3 Context-Adaptive Binary Arithmetic Coding (CABAC)
// arithmetic decoding engine, context initialization, and syntax element decoders.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

// Packed CABAC lookup table indexed by `(state << 1) | mps` (0..127).
// Bytes 0..3 = rangeLPS[q=0..3], byte 4 = MPS next (state<<1)|mps, byte 5 = LPS next (state<<1)|mps.
const H264_CABAC_STATE64: u64[128] = [
    0x0102F0D0B080, 0x0003F0D0B080, 0x0004E3C5A780, 0x0105E3C5A780,
    0x0206D8BB9E80, 0x0307D8BB9E80, 0x0408CDB2967B, 0x0509CDB2967B,
    0x040AC3A98E74, 0x050BC3A98E74, 0x080CB9A0876F, 0x090DB9A0876F,
    0x080EAF988069, 0x090FAF988069, 0x0A10A6907A64, 0x0B11A6907A64,
    0x0C129E89745F, 0x0D139E89745F, 0x0E1496826E5A, 0x0F1596826E5A,
    0x10168E7B6855, 0x11178E7B6855, 0x121887756351, 0x131987756351,
    0x121A806F5E4D, 0x131B806F5E4D, 0x161C7A695949, 0x171D7A695949,
    0x161E74645545, 0x171F74645545, 0x18206E5F5042, 0x19216E5F5042,
    0x1A22685A4C3E, 0x1B23685A4C3E, 0x1A246356483B, 0x1B256356483B,
    0x1E265E514538, 0x1F275E514538, 0x1E28594D4135, 0x1F29594D4135,
    0x202A55493E33, 0x212B55493E33, 0x202C50453B30, 0x212D50453B30,
    0x242E4C42382E, 0x252F4C42382E, 0x2430483F352B, 0x2531483F352B,
    0x2632453B3229, 0x2733453B3229, 0x263441383027, 0x273541383027,
    0x2A363E362D25, 0x2B373E362D25, 0x2A383B332B23, 0x2B393B332B23,
    0x2C3A38302921, 0x2D3B38302921, 0x2C3C352E2720, 0x2D3D352E2720,
    0x2E3E322B251E, 0x2F3F322B251E, 0x30403029231D, 0x31413029231D,
    0x30422D27211B, 0x31432D27211B, 0x32442B251F1A, 0x33452B251F1A,
    0x344629231E18, 0x354729231E18, 0x344827211C17, 0x354927211C17,
    0x364A25201B16, 0x374B25201B16, 0x364C231E1A15, 0x374D231E1A15,
    0x384E211D1814, 0x394F211D1814, 0x3A501F1B1713, 0x3B511F1B1713,
    0x3A521E1A1612, 0x3B531E1A1612, 0x3C541C191511, 0x3D551C191511,
    0x3C561B171410, 0x3D571B171410, 0x3C581916130F, 0x3D591916130F,
    0x3E5A1815120E, 0x3F5B1815120E, 0x405C1714110E, 0x415D1714110E,
    0x405E1613100D, 0x415F1613100D, 0x426015120F0C, 0x436115120F0C,
    0x426214110E0C, 0x436314110E0C, 0x426413100E0B, 0x436513100E0B,
    0x4466120F0D0B, 0x4567120F0D0B, 0x4468110F0C0A, 0x4569110F0C0A,
    0x466A100E0C0A, 0x476B100E0C0A, 0x466C0F0D0B09, 0x476D0F0D0B09,
    0x466E0E0C0B09, 0x476F0E0C0B09, 0x48700E0C0A08, 0x49710E0C0A08,
    0x48720D0B0908, 0x49730D0B0908, 0x48740C0B0907, 0x49750C0B0907,
    0x4A760C0A0907, 0x4B770C0A0907, 0x4A780B0A0807, 0x4B790B0A0807,
    0x4A7A0B090806, 0x4B7B0B090806, 0x4C7C0A090706, 0x4D7D0A090706,
    0x4C7C09080706, 0x4D7D09080706, 0x7E7E02020202, 0x7F7F02020202,
];

// Packed CABAC lookup table (512 x u32 = 2 KB, single load per bin):
// bits 0..7   = rangeLPS[(qIdx << 7) | packed],
// bits 8..15  = renorm shift count for rangeLPS,
// bits 16..23 = MPS next state,
// bits 24..31 = LPS next state.
const H264_CABAC_PACK: u32[512] = [
    0x01020180, 0x00030180, 0x00040180, 0x01050180, 0x02060180, 0x03070180, 0x0408027B, 0x0509027B,
    0x040A0274, 0x050B0274, 0x080C026F, 0x090D026F, 0x080E0269, 0x090F0269, 0x0A100264, 0x0B110264,
    0x0C12025F, 0x0D13025F, 0x0E14025A, 0x0F15025A, 0x10160255, 0x11170255, 0x12180251, 0x13190251,
    0x121A024D, 0x131B024D, 0x161C0249, 0x171D0249, 0x161E0245, 0x171F0245, 0x18200242, 0x19210242,
    0x1A22033E, 0x1B23033E, 0x1A24033B, 0x1B25033B, 0x1E260338, 0x1F270338, 0x1E280335, 0x1F290335,
    0x202A0333, 0x212B0333, 0x202C0330, 0x212D0330, 0x242E032E, 0x252F032E, 0x2430032B, 0x2531032B,
    0x26320329, 0x27330329, 0x26340327, 0x27350327, 0x2A360325, 0x2B370325, 0x2A380323, 0x2B390323,
    0x2C3A0321, 0x2D3B0321, 0x2C3C0320, 0x2D3D0320, 0x2E3E041E, 0x2F3F041E, 0x3040041D, 0x3141041D,
    0x3042041B, 0x3143041B, 0x3244041A, 0x3345041A, 0x34460418, 0x35470418, 0x34480417, 0x35490417,
    0x364A0416, 0x374B0416, 0x364C0415, 0x374D0415, 0x384E0414, 0x394F0414, 0x3A500413, 0x3B510413,
    0x3A520412, 0x3B530412, 0x3C540411, 0x3D550411, 0x3C560410, 0x3D570410, 0x3C58050F, 0x3D59050F,
    0x3E5A050E, 0x3F5B050E, 0x405C050E, 0x415D050E, 0x405E050D, 0x415F050D, 0x4260050C, 0x4361050C,
    0x4262050C, 0x4363050C, 0x4264050B, 0x4365050B, 0x4466050B, 0x4567050B, 0x4468050A, 0x4569050A,
    0x466A050A, 0x476B050A, 0x466C0509, 0x476D0509, 0x466E0509, 0x476F0509, 0x48700508, 0x49710508,
    0x48720508, 0x49730508, 0x48740607, 0x49750607, 0x4A760607, 0x4B770607, 0x4A780607, 0x4B790607,
    0x4A7A0606, 0x4B7B0606, 0x4C7C0606, 0x4D7D0606, 0x4C7C0606, 0x4D7D0606, 0x7E7E0702, 0x7F7F0702,
    0x010201B0, 0x000301B0, 0x000401A7, 0x010501A7, 0x0206019E, 0x0307019E, 0x04080196, 0x05090196,
    0x040A018E, 0x050B018E, 0x080C0187, 0x090D0187, 0x080E0180, 0x090F0180, 0x0A10027A, 0x0B11027A,
    0x0C120274, 0x0D130274, 0x0E14026E, 0x0F15026E, 0x10160268, 0x11170268, 0x12180263, 0x13190263,
    0x121A025E, 0x131B025E, 0x161C0259, 0x171D0259, 0x161E0255, 0x171F0255, 0x18200250, 0x19210250,
    0x1A22024C, 0x1B23024C, 0x1A240248, 0x1B250248, 0x1E260245, 0x1F270245, 0x1E280241, 0x1F290241,
    0x202A033E, 0x212B033E, 0x202C033B, 0x212D033B, 0x242E0338, 0x252F0338, 0x24300335, 0x25310335,
    0x26320332, 0x27330332, 0x26340330, 0x27350330, 0x2A36032D, 0x2B37032D, 0x2A38032B, 0x2B39032B,
    0x2C3A0329, 0x2D3B0329, 0x2C3C0327, 0x2D3D0327, 0x2E3E0325, 0x2F3F0325, 0x30400323, 0x31410323,
    0x30420321, 0x31430321, 0x3244041F, 0x3345041F, 0x3446041E, 0x3547041E, 0x3448041C, 0x3549041C,
    0x364A041B, 0x374B041B, 0x364C041A, 0x374D041A, 0x384E0418, 0x394F0418, 0x3A500417, 0x3B510417,
    0x3A520416, 0x3B530416, 0x3C540415, 0x3D550415, 0x3C560414, 0x3D570414, 0x3C580413, 0x3D590413,
    0x3E5A0412, 0x3F5B0412, 0x405C0411, 0x415D0411, 0x405E0410, 0x415F0410, 0x4260050F, 0x4361050F,
    0x4262050E, 0x4363050E, 0x4264050E, 0x4365050E, 0x4466050D, 0x4567050D, 0x4468050C, 0x4569050C,
    0x466A050C, 0x476B050C, 0x466C050B, 0x476D050B, 0x466E050B, 0x476F050B, 0x4870050A, 0x4971050A,
    0x48720509, 0x49730509, 0x48740509, 0x49750509, 0x4A760509, 0x4B770509, 0x4A780508, 0x4B790508,
    0x4A7A0508, 0x4B7B0508, 0x4C7C0607, 0x4D7D0607, 0x4C7C0607, 0x4D7D0607, 0x7E7E0702, 0x7F7F0702,
    0x010201D0, 0x000301D0, 0x000401C5, 0x010501C5, 0x020601BB, 0x030701BB, 0x040801B2, 0x050901B2,
    0x040A01A9, 0x050B01A9, 0x080C01A0, 0x090D01A0, 0x080E0198, 0x090F0198, 0x0A100190, 0x0B110190,
    0x0C120189, 0x0D130189, 0x0E140182, 0x0F150182, 0x1016027B, 0x1117027B, 0x12180275, 0x13190275,
    0x121A026F, 0x131B026F, 0x161C0269, 0x171D0269, 0x161E0264, 0x171F0264, 0x1820025F, 0x1921025F,
    0x1A22025A, 0x1B23025A, 0x1A240256, 0x1B250256, 0x1E260251, 0x1F270251, 0x1E28024D, 0x1F29024D,
    0x202A0249, 0x212B0249, 0x202C0245, 0x212D0245, 0x242E0242, 0x252F0242, 0x2430033F, 0x2531033F,
    0x2632033B, 0x2733033B, 0x26340338, 0x27350338, 0x2A360336, 0x2B370336, 0x2A380333, 0x2B390333,
    0x2C3A0330, 0x2D3B0330, 0x2C3C032E, 0x2D3D032E, 0x2E3E032B, 0x2F3F032B, 0x30400329, 0x31410329,
    0x30420327, 0x31430327, 0x32440325, 0x33450325, 0x34460323, 0x35470323, 0x34480321, 0x35490321,
    0x364A0320, 0x374B0320, 0x364C041E, 0x374D041E, 0x384E041D, 0x394F041D, 0x3A50041B, 0x3B51041B,
    0x3A52041A, 0x3B53041A, 0x3C540419, 0x3D550419, 0x3C560417, 0x3D570417, 0x3C580416, 0x3D590416,
    0x3E5A0415, 0x3F5B0415, 0x405C0414, 0x415D0414, 0x405E0413, 0x415F0413, 0x42600412, 0x43610412,
    0x42620411, 0x43630411, 0x42640410, 0x43650410, 0x4466050F, 0x4567050F, 0x4468050F, 0x4569050F,
    0x466A050E, 0x476B050E, 0x466C050D, 0x476D050D, 0x466E050C, 0x476F050C, 0x4870050C, 0x4971050C,
    0x4872050B, 0x4973050B, 0x4874050B, 0x4975050B, 0x4A76050A, 0x4B77050A, 0x4A78050A, 0x4B79050A,
    0x4A7A0509, 0x4B7B0509, 0x4C7C0509, 0x4D7D0509, 0x4C7C0508, 0x4D7D0508, 0x7E7E0702, 0x7F7F0702,
    0x010201F0, 0x000301F0, 0x000401E3, 0x010501E3, 0x020601D8, 0x030701D8, 0x040801CD, 0x050901CD,
    0x040A01C3, 0x050B01C3, 0x080C01B9, 0x090D01B9, 0x080E01AF, 0x090F01AF, 0x0A1001A6, 0x0B1101A6,
    0x0C12019E, 0x0D13019E, 0x0E140196, 0x0F150196, 0x1016018E, 0x1117018E, 0x12180187, 0x13190187,
    0x121A0180, 0x131B0180, 0x161C027A, 0x171D027A, 0x161E0274, 0x171F0274, 0x1820026E, 0x1921026E,
    0x1A220268, 0x1B230268, 0x1A240263, 0x1B250263, 0x1E26025E, 0x1F27025E, 0x1E280259, 0x1F290259,
    0x202A0255, 0x212B0255, 0x202C0250, 0x212D0250, 0x242E024C, 0x252F024C, 0x24300248, 0x25310248,
    0x26320245, 0x27330245, 0x26340241, 0x27350241, 0x2A36033E, 0x2B37033E, 0x2A38033B, 0x2B39033B,
    0x2C3A0338, 0x2D3B0338, 0x2C3C0335, 0x2D3D0335, 0x2E3E0332, 0x2F3F0332, 0x30400330, 0x31410330,
    0x3042032D, 0x3143032D, 0x3244032B, 0x3345032B, 0x34460329, 0x35470329, 0x34480327, 0x35490327,
    0x364A0325, 0x374B0325, 0x364C0323, 0x374D0323, 0x384E0321, 0x394F0321, 0x3A50041F, 0x3B51041F,
    0x3A52041E, 0x3B53041E, 0x3C54041C, 0x3D55041C, 0x3C56041B, 0x3D57041B, 0x3C580419, 0x3D590419,
    0x3E5A0418, 0x3F5B0418, 0x405C0417, 0x415D0417, 0x405E0416, 0x415F0416, 0x42600415, 0x43610415,
    0x42620414, 0x43630414, 0x42640413, 0x43650413, 0x44660412, 0x45670412, 0x44680411, 0x45690411,
    0x466A0410, 0x476B0410, 0x466C050F, 0x476D050F, 0x466E050E, 0x476F050E, 0x4870050E, 0x4971050E,
    0x4872050D, 0x4973050D, 0x4874050C, 0x4975050C, 0x4A76050C, 0x4B77050C, 0x4A78050B, 0x4B79050B,
    0x4A7A050B, 0x4B7B050B, 0x4C7C050A, 0x4D7D050A, 0x4C7C0509, 0x4D7D0509, 0x7E7E0702, 0x7F7F0702,
];

struct H264Cabac {
    range:             u32     = 510,
    offset:            u64     = 0,
    byte_pos:          i64     = 0,
    cur_byte:          u32     = 0,
    bits_left:         i32     = 0,
    overread:          bool    = false,
    ctx:               u8[436] = [0; 436],
    sig_pos64:         u8[64]  = [0; 64],
    cached_valid:      bool    = false,
    cached_slice_type: i32     = 0,
    cached_init_idc:   i32     = 0,
    cached_qp:         i32     = 0,
    cached_ctx:        u8[436] = [0; 436],
    // Cold mirror arrays updated only on slice init for unit-test inspection.
    state: u8[436] = [0; 436],
    mps:   u8[436] = [0; 436],
}

checkfree fn h264_cabac_refill_tail(
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    rbsp:      const u8[:],
) {
    var cur_bp = byte_pos;
    var cur_bl = bits_left;
    var off = offset;
    for _ in 4 {
        if cur_bl < 0 || cur_bl > 40 || cur_bp < 0 || cur_bp >= rbsp.len { break; }
        let shift = (40 - cur_bl) as! u32;
        off |= (rbsp[cur_bp] as! u64) << shift;
        cur_bp += 1;
        cur_bl += 8;
    }
    offset = off;
    byte_pos = cur_bp;
    bits_left = cur_bl;
}

checkfree fn h264_cabac_refill_local(
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    rbsp:      const u8[:],
) {
    let bp = byte_pos;
    let bp_end = bp + 4;
    let bl = bits_left;
    if bl >= 0 && bl <= 16 && bp >= 0 && bp <= bp_end && bp_end <= rbsp.len {
        let tail = rbsp[bp..bp_end];
        guard tail.len >= 4 else { return; }
        let b0: u64 = tail[0];
        let b1: u64 = tail[1];
        let b2: u64 = tail[2];
        let b3: u64 = tail[3];
        let w:  u64 = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
        offset |= w << ((16 - bl) as! u32);
        byte_pos = bp_end;
        bits_left = bl + 32;
        return;
    }
    h264_cabac_refill_tail(offset, byte_pos, bits_left, rbsp);
}

checkfree fn h264_cabac_refill_one(
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) {
    if bits_left < 0 {
        bits_left = 0;
        overread = true;
        return;
    }
    var bp = byte_pos;
    var bl = bits_left;
    let bp_end = bp + 4;
    if bl <= 16 && bp >= 0 && bp <= bp_end && bp_end <= rbsp.len {
        let tail = rbsp[bp..bp_end];
        guard tail.len >= 4 else { return; }
        let b0: u64 = tail[0];
        let b1: u64 = tail[1];
        let b2: u64 = tail[2];
        let b3: u64 = tail[3];
        let w:  u64 = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
        offset |= w << ((16 - bl) as! u32);
        byte_pos = bp_end;
        bits_left = bl + 32;
        return;
    }
    var off = offset;
    for _ in 4 {
        if bl < 0 || bl > 40 || bp < 0 || bp >= rbsp.len { break; }
        let shift = (40 - bl) as! u32;
        off |= (rbsp[bp] as! u64) << shift;
        bp += 1;
        bl += 8;
    }
    offset = off;
    byte_pos = bp;
    bits_left = bl;
}

checkfree inline fn h264_cabac_refill_cold(
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) {
    let bl = bits_left;
    if bl < 0 {
        bits_left = 0;
        overread = true;
        return;
    }
    let bp = byte_pos;
    if rbsp.len >= 4 && bp >= 0 && bp <= rbsp.len - 4 {
        let w4 = ((rbsp[bp] as! u64) << 24)
            | ((rbsp[bp + 1] as! u64) << 16)
            | ((rbsp[bp + 2] as! u64) << 8)
            | rbsp[bp + 3];
        offset |= w4 << ((16 - bl) as! u32);
        byte_pos = bp + 4;
        bits_left = bl + 32;
        return;
    }
    if bp >= 0 && bp < rbsp.len {
        var cur_bp = bp;
        var cur_bl = bl;
        var off = offset;
        for _ in 4 {
            if cur_bp < 0 || cur_bp >= rbsp.len || cur_bl > 24 { break; }
            let b: u64 = rbsp[cur_bp];
            off |= b << ((40 - cur_bl) as! u32);
            cur_bp += 1;
            cur_bl += 8;
        }
        offset = off;
        byte_pos = cur_bp;
        bits_left = cur_bl;
    }
}

checkfree inline fn h264_cabac_renorm_local(
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) {
    if range < 256 {
        let shift = (clz(range) - 55) as! i32;
        range <<= (shift as! u32);
        offset <<= (shift as! u32);
        bits_left -= shift;
        if bits_left < 8 {
            h264_cabac_refill_cold(offset, byte_pos, bits_left, overread, rbsp);
        }
    }
}

checkfree inline fn h264_cabac_dec_bin_tbl_inbounds(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    guard ctx_idx >= 0 && ctx_idx < ctx_arr.len else { return 0; }
    let packed:    i64 = ctx_arr[ctx_idx] & 127;
    let q_off:     i64 = (((range << 1) & 0x180) | (packed as! u32)) & 511;
    let p:         u32 = H264_CABAC_PACK[q_off];
    let range_lps: u32 = p & 0xFF;
    let r_mps:     u32 = range - range_lps;
    let off_hi:    u32 = (offset >> 48) as! u32;
    if off_hi < r_mps {
        ctx_arr[ctx_idx] = (p >> 16) as! u8;
        if r_mps < 256 {
            range = r_mps << 1;
            offset <<= 1;
            bits_left -= 1;
            if bits_left < 8 { h264_cabac_refill_cold(offset, byte_pos, bits_left, overread, rbsp); }
        } else {
            range = r_mps;
        }
        return (packed as! i32) & 1;
    }
    offset = (offset - ((r_mps as! u64) << 48));
    ctx_arr[ctx_idx] = (p >> 24) as! u8;
    let shift: i32 = ((p >> 8) & 15) as! i32;
    range = range_lps << (shift as! u32);
    offset <<= (shift as! u32);
    bits_left -= shift;
    if bits_left < 8 { h264_cabac_refill_cold(offset, byte_pos, bits_left, overread, rbsp); }
    return ((packed as! i32) & 1) ^ 1;
}

checkfree inline fn h264_cabac_dec_bin_raw(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    guard ctx_idx >= 0 && ctx_idx < ctx_arr.len else {
        overread = true;
        return 0;
    }
    let packed:    i64 = ctx_arr[ctx_idx] & 127;
    let q_off:     i64 = (((range << 1) & 0x180) | (packed as! u32)) & 511;
    let p:         u32 = H264_CABAC_PACK[q_off];
    let range_lps: u32 = p & 0xFF;
    let r_mps:     u32 = range - range_lps;
    let off_hi:    u32 = (offset >> 48) as! u32;
    if off_hi < r_mps {
        ctx_arr[ctx_idx] = (p >> 16) as! u8;
        if r_mps < 256 {
            range = r_mps << 1;
            offset <<= 1;
            bits_left -= 1;
            if bits_left < 8 { h264_cabac_refill_cold(offset, byte_pos, bits_left, overread, rbsp); }
        } else {
            range = r_mps;
        }
        return (packed as! i32) & 1;
    }
    offset = (offset - ((r_mps as! u64) << 48));
    ctx_arr[ctx_idx] = (p >> 24) as! u8;
    let shift: i32 = ((p >> 8) & 15) as! i32;
    range = range_lps << (shift as! u32);
    offset <<= (shift as! u32);
    bits_left -= shift;
    if bits_left < 8 { h264_cabac_refill_cold(offset, byte_pos, bits_left, overread, rbsp); }
    return ((packed as! i32) & 1) ^ 1;
}

checkfree inline fn h264_cabac_dec_bin_fast(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    guard ctx_arr.len >= 436 && ctx_idx >= 0 && ctx_idx < 436 else {
        overread = true;
        return 0;
    }
    return h264_cabac_dec_bin_raw(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx_idx);
}

checkfree inline fn h264_cabac_dec_bin_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    return h264_cabac_dec_bin_fast(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx_idx);
}

checkfree inline fn h264_cabac_dec_bypass_local(
    range:     u32,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) -> i32 {
    bits_left -= 1;
    var off = offset << 1;
    let r48:    u64 = (range as! u64) << 48;
    let res:    u64 = if off >= r48 { 1 } else { 0 };
    let mask64: u64 = 0 - res;
    off -= r48 & mask64;
    offset = off;
    if bits_left < 8 {
        h264_cabac_refill_cold(offset, byte_pos, bits_left, overread, rbsp);
    }
    return res as! i32;
}

fn h264_cabac_reinit_engine(c: H264Cabac&, rbsp: const u8[:], start_byte: i64) -> bool {
    c.byte_pos = start_byte;
    c.cur_byte = 0;
    c.bits_left = 0;
    c.overread = false;
    c.range = 510;
    c.offset = 0;
    let end_b = start_byte + 2;
    guard start_byte >= 0 && start_byte <= end_b && end_b <= rbsp.len else {
        c.overread = true;
        return false;
    }
    let head = rbsp[start_byte..end_b];
    guard head.len >= 2 else {
        c.overread = true;
        return false;
    }
    let b0 = head[0] as! u64;
    let b1 = head[1] as! u64;
    c.offset = (b0 << 49) | (b1 << 41);
    c.byte_pos = start_byte + 2;
    c.bits_left = 7;
    h264_cabac_refill_local(c.offset, c.byte_pos, c.bits_left, rbsp);
    return true;
}

checkfree fn h264_cabac_init_ctx_entry(c: H264Cabac&, idx: i64, m: i32, n: i32, qp: i32) {
    guard idx >= 0 && idx < H264_CABAC_NUM_CTX else { return; }
    var pre = ((m * qp) >> 4) + n;
    if pre < 1 { pre = 1; } else if pre > 126 { pre = 126; }
    if pre <= 63 {
        let st = (63 - pre) as! u8;
        c.ctx[idx] = st << 1;
        c.state[idx] = st;
        c.mps[idx] = 0;
    } else {
        let st = (pre - 64) as! u8;
        c.ctx[idx] = (st << 1) | 1;
        c.state[idx] = st;
        c.mps[idx] = 1;
    }
}

checkfree fn h264_cabac_init_contexts(c: H264Cabac&, slice_type: i32, cabac_init_idc: i32, slice_qp_y: i32) {
    var qp = slice_qp_y;
    if qp < 0 { qp = 0; } else if qp > 51 { qp = 51; }

    for i in 276 {
        var m: i32 = 0;
        var n: i32 = 0;
        if slice_type == H264_SLICE_I {
            m = H264_CABAC_I_M[i];
            n = H264_CABAC_I_N[i];
        } else if cabac_init_idc == 1 {
            m = H264_CABAC_PB1_M[i];
            n = H264_CABAC_PB1_N[i];
        } else if cabac_init_idc == 2 {
            m = H264_CABAC_PB2_M[i];
            n = H264_CABAC_PB2_N[i];
        } else {
            m = H264_CABAC_PB0_M[i];
            n = H264_CABAC_PB0_N[i];
        }
        h264_cabac_init_ctx_entry(c, i, m, n, qp);
    }
    for i in 37 {
        var m: i32 = 0;
        var n: i32 = 0;
        if slice_type == H264_SLICE_I {
            m = H264_CABAC_8X8_I_M[i];
            n = H264_CABAC_8X8_I_N[i];
        } else if cabac_init_idc == 1 {
            m = H264_CABAC_8X8_PB1_M[i];
            n = H264_CABAC_8X8_PB1_N[i];
        } else if cabac_init_idc == 2 {
            m = H264_CABAC_8X8_PB2_M[i];
            n = H264_CABAC_8X8_PB2_N[i];
        } else {
            m = H264_CABAC_8X8_PB0_M[i];
            n = H264_CABAC_8X8_PB0_N[i];
        }
        h264_cabac_init_ctx_entry(c, 399 + i, m, n, qp);
    }
}

fn h264_cabac_init(
    c:              H264Cabac&,
    rbsp:           const u8[:],
    start_byte:     i64,
    slice_type:     i32,
    cabac_init_idc: i32,
    slice_qp_y:     i32,
) -> bool {
    let qp = clamp(slice_qp_y, 0, 51);
    if c.cached_valid && c.cached_slice_type == slice_type &&
        c.cached_init_idc == cabac_init_idc && c.cached_qp == qp {
        c.ctx = c.cached_ctx;
    } else {
        h264_cabac_init_contexts(c, slice_type, cabac_init_idc, qp);
        c.cached_valid = true;
        c.cached_slice_type = slice_type;
        c.cached_init_idc = cabac_init_idc;
        c.cached_qp = qp;
        c.cached_ctx = c.ctx;
    }
    return h264_cabac_reinit_engine(c, rbsp, start_byte);
}

// Decodes one regular binary decision using probability model `ctx_idx`.
checkfree inline fn h264_cabac_dec_bin(c: H264Cabac&, rbsp: const u8[:], ctx_idx: i64) -> i32 {
    return h264_cabac_dec_bin_local(c.ctx[..], c.range, c.offset, c.byte_pos, c.bits_left, c.overread, rbsp, ctx_idx);
}

// Decodes one termination bin (Section 9.3.3.2.4, ctxIdx 276).
checkfree inline fn h264_cabac_dec_term(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    let r = c.range - 2;
    let r48 = (r as! u64) << 48;
    if c.offset >= r48 {
        c.range = r;
        c.byte_pos -= (c.bits_left >> 3);
        c.bits_left &= 7;
        return 1;
    }
    if r >= 256 {
        c.range = r;
        return 0;
    }
    c.range = r << 1;
    c.offset <<= 1;
    c.bits_left -= 1;
    if c.bits_left < 8 {
        var to = c.offset;
        var tbp = c.byte_pos;
        var tbl = c.bits_left;
        var tov = c.overread;
        h264_cabac_refill_cold(to, tbp, tbl, tov, rbsp);
        c.offset = to;
        c.byte_pos = tbp;
        c.bits_left = tbl;
        c.overread = tov;
    }
    return 0;
}

checkfree inline fn h264_cabac_dec_mb_skip(c: H264Cabac&, rbsp: const u8[:], is_b: bool, cond_a: i64, cond_b: i64) -> bool {
    let base: i64 = if is_b { 24 } else { 11 };
    let ctx_arr = c.ctx[..];
    guard ctx_arr.len >= 436 else { return false; }
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let res = h264_cabac_dec_bin_tbl_inbounds(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, base + cond_a + cond_b);
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res != 0;
}

fn h264_cabac_dec_i_suffix(
    c:       H264Cabac&,
    rbsp:    const u8[:],
    cbp_ctx: i64,
    ch0_ctx: i64,
    ch1_ctx: i64,
    m0_ctx:  i64,
    m1_ctx:  i64,
) -> i32 {
    if h264_cabac_dec_term(c, rbsp) != 0 { return 25; }
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let cbp_luma = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, cbp_ctx);
    var cbp_chroma: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, ch0_ctx) != 0 {
        cbp_chroma = 1 + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, ch1_ctx);
    }
    let m0 = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, m0_ctx);
    let m1 = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, m1_ctx);
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return 1 + ((m0 << 1) | m1) + cbp_chroma * 4 + cbp_luma * 12;
}

fn h264_cabac_dec_mb_type_i(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 3 + cond_a + cond_b) == 0 { return 0; }
    return h264_cabac_dec_i_suffix(c, rbsp, 6, 7, 8, 9, 10);
}

fn h264_cabac_dec_mb_type_p(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var res: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 14) == 0 {
        if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 15) == 0 {
            res = if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 16) == 0 { 0 } else { 3 };
        } else {
            res = if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 17) == 0 { 2 } else { 1 };
        }
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return res;
    }
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 17) == 0 {
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return 5;
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return 5 + h264_cabac_dec_i_suffix(c, rbsp, 18, 19, 19, 20, 20);
}

fn h264_cabac_dec_sub_mb_type_p(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var res: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 21) == 0 {
        if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 22) == 0 {
            res = 1;
        } else {
            res = if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 23) != 0 { 2 } else { 3 };
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

fn h264_cabac_dec_b_tail(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32) == 0 {
        let a = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        let b = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        let d = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return 12 + (a << 2) + (b << 1) + d;
    }
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32) == 0 {
        var res: i32 = 23;
        if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32) == 0 {
            res = 20 + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        } else if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32) != 0 {
            c.range = range;
            c.offset = offset;
            c.byte_pos = byte_pos;
            c.bits_left = bits_left;
            c.overread = overread;
            return 23 + h264_cabac_dec_i_suffix(c, rbsp, 33, 34, 34, 35, 35);
        }
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return res;
    }
    let res: i32 = if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32) == 0 { 11 } else { 22 };
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

fn h264_cabac_dec_mb_type_b(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 27 + cond_a + cond_b) == 0 {
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return 0;
    }
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 30) == 0 {
        let res = 1 + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return res;
    }
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 31) == 0 {
        let a = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        let b = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        let d = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 32);
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return 3 + (a << 2) + (b << 1) + d;
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return h264_cabac_dec_b_tail(c, rbsp);
}

fn h264_cabac_dec_sub_mb_type_b(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var res: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 36) != 0 {
        if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 37) == 0 {
            res = 1 + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39);
        } else if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 38) == 0 {
            let a = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39);
            res = 3 + (a << 1) + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39);
        } else if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39) == 0 {
            let a = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39);
            res = 7 + (a << 1) + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39);
        } else {
            res = 11 + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 39);
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

checkfree inline fn h264_cabac_dec_i4_flag(c: H264Cabac&, rbsp: const u8[:]) -> bool {
    return h264_cabac_dec_bin(c, rbsp, 68) != 0;
}

checkfree fn h264_cabac_dec_i4_rem(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var v: i32 = 0;
    const for <I> in [0, 1, 2] {
        v |= h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 69) << I;
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return v;
}

fn h264_cabac_dec_chroma_mode(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 64 + cond_a + cond_b) == 0 { return 0; }
    if h264_cabac_dec_bin(c, rbsp, 67) == 0 { return 1; }
    return if h264_cabac_dec_bin(c, rbsp, 67) == 0 { 2 } else { 3 };
}

checkfree inline fn h264_cabac_dec_t8x8(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> bool {
    return h264_cabac_dec_bin(c, rbsp, 399 + cond_a + cond_b) != 0;
}

checkfree inline fn h264_cabac_dec_qp_unary(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) -> i32 {
    var u:   i32 = 1;
    var ctx: i64 = 62;
    while h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx) != 0 {
        u += 1;
        ctx = 63;
        if u > 64 || overread { return 0; }
    }
    let mag = (u + 1) >> 1;
    return if (u & 1) != 0 { mag } else { -mag };
}

checkfree fn h264_cabac_dec_qp_delta(c: H264Cabac&, rbsp: const u8[:], prev_nz: bool) -> i32 {
    let inc0: i64 = if prev_nz { 1 } else { 0 };
    if h264_cabac_dec_bin(c, rbsp, 60 + inc0) == 0 { return 0; }
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let res = h264_cabac_dec_qp_unary(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp);
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

checkfree fn h264_cabac_dec_ref_idx(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var idx: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 54 + cond_a + 2 * cond_b) != 0 {
        idx = 1;
        var ctx: i64 = 58;
        while h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, ctx) != 0 {
            idx += 1;
            ctx = 59;
            if idx >= 32 || overread {
                idx = 0;
                break;
            }
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return idx;
}

checkfree fn h264_cabac_dec_egk_suffix_bp(
    range:    u32,
    sent_off: u64&,
    byte_pos: i64&,
    rbsp:     const u8[:],
    k:        i32,
) -> i32 {
    var exp = k;
    var off = sent_off;
    var bp = byte_pos;
    while h264_cabac_dec_bypass_bp(range, off, bp, rbsp) != 0 {
        exp += 1;
        if exp > 24 || (off & 0x0000FFFFFFFFFFFF) == 0 {
            sent_off = off;
            byte_pos = bp;
            return 0;
        }
    }
    var suf: i32 = 0;
    for _ in exp { suf = (suf << 1) | h264_cabac_dec_bypass_bp(range, off, bp, rbsp); }
    sent_off = off;
    byte_pos = bp;
    let base: i32 = ((1 as! i32) << (exp as! u32)) - ((1 as! i32) << (k as! u32));
    return base + suf;
}

checkfree inline fn h264_cabac_dec_mvd_prefix_bp(
    mvd_ctx: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
) -> i32 {
    guard mvd_ctx.len >= 7 else { return 1; }
    var mag: i32 = 1;
    while mag < 9 {
        let idx: i64 = 3 + (if mag < 4 { mag - 1 } else { 3 });
        guard idx >= 3 && idx <= 6 else { break; }
        if h264_cabac_dec_bin_bl_bp(mvd_ctx, r, off, bp, rbsp, idx) == 0 {
            break;
        }
        mag += 1;
    }
    return mag;
}

checkfree inline fn h264_cabac_dec_mvd_comp_bp(
    ctx_arr: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
    comp:    i64,
    abs_sum: i32,
) -> i32 {
    let base: i64 = if comp == 0 { 40 } else { 47 };
    guard ctx_arr.len >= 436 else {
        off &= 0xFFFF000000000000;
        return 0;
    }
    let mvd_ctx = ctx_arr[base..(base + 7)];
    let inc0: i64 = if abs_sum > 32 { 2 } else if abs_sum > 2 { 1 } else { 0 };
    guard mvd_ctx.len >= 7 && inc0 >= 0 && inc0 <= 2 else { return 0; }
    if h264_cabac_dec_bin_bl_bp(mvd_ctx, r, off, bp, rbsp, inc0) == 0 {
        return 0;
    }
    var mag = h264_cabac_dec_mvd_prefix_bp(mvd_ctx, r, off, bp, rbsp);
    if mag == 9 {
        mag += h264_cabac_dec_egk_suffix_bp(r, off, bp, rbsp, 3);
    }
    return if h264_cabac_dec_bypass_bp(r, off, bp, rbsp) != 0 { -mag } else { mag };
}

checkfree fn h264_cabac_dec_egk_suffix_local(
    range:     u32,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    k:         i32,
) -> i32 {
    var exp = k;
    while h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp) != 0 {
        exp += 1;
        if exp > 24 || overread { return 0; }
    }
    var suf: i32 = 0;
    for _ in exp { suf = (suf << 1) | h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp); }
    let base: i32 = ((1 as! i32) << (exp as! u32)) - ((1 as! i32) << (k as! u32));
    return base + suf;
}

checkfree inline fn h264_cabac_dec_mvd_prefix_local(
    mvd_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) -> i32 {
    guard mvd_ctx.len >= 7 else { return 1; }
    var mag: i32 = 1;
    while mag < 9 {
        let off: i64 = 3 + (if mag < 4 { mag - 1 } else { 3 });
        guard off >= 3 && off <= 6 else { break; }
        if h264_cabac_dec_bin_tbl_inbounds(mvd_ctx, range, offset, byte_pos, bits_left, overread, rbsp, off) == 0 {
            break;
        }
        mag += 1;
    }
    return mag;
}

checkfree inline fn h264_cabac_dec_mvd_comp_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    comp:      i64,
    abs_sum:   i32,
) -> i32 {
    let base: i64 = if comp == 0 { 40 } else { 47 };
    guard ctx_arr.len >= 436 else {
        overread = true;
        return 0;
    }
    let mvd_ctx = ctx_arr[base..(base + 7)];
    let inc0: i64 = if abs_sum > 32 { 2 } else if abs_sum > 2 { 1 } else { 0 };
    guard mvd_ctx.len >= 7 && inc0 >= 0 && inc0 <= 2 else { return 0; }
    if h264_cabac_dec_bin_tbl_inbounds(mvd_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc0) == 0 {
        return 0;
    }
    var mag = h264_cabac_dec_mvd_prefix_local(mvd_ctx, range, offset, byte_pos, bits_left, overread, rbsp);
    if mag == 9 {
        var to = offset;
        var tbp = byte_pos;
        var tbl = bits_left;
        var tov = overread;
        mag += h264_cabac_dec_egk_suffix_local(range, to, tbp, tbl, tov, rbsp, 3);
        offset = to;
        byte_pos = tbp;
        bits_left = tbl;
        overread = tov;
    }
    return if h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp) != 0 { -mag } else { mag };
}

checkfree fn h264_cabac_dec_mvd_comp(c: H264Cabac&, rbsp: const u8[:], comp: i64, abs_sum: i32) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let res = h264_cabac_dec_mvd_comp_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, comp, abs_sum,
    );
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

// Packs `(sig_inc << 8) | last_inc` into one scalar so callers inline without multi-return.
checkfree inline fn h264_cabac_sig_inc(cat: i64, i: i64) -> i64 {
    if cat == 5 {
        guard i >= 0 && i < 63 else { return 0; }
        let sig:  i64 = H264_SIG_8X8_INC[i];
        let last: i64 = H264_LAST_8X8_INC[i];
        return (sig << 8) | last;
    }
    let inc: i64 = if cat == 3 && i > 2 { 2 } else { i };
    return (inc << 8) | inc;
}

checkfree inline fn h264_cabac_dec_sig_pos_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    sig_base:  i64,
    last_base: i64,
    sig_pos:   u8[:],
) -> i64 {
    let limit = max_coeff - 1;
    guard limit >= 0 && limit < sig_pos.len else { return 0; }
    var n_sig: i64 = 0;
    for i in limit {
        let packed = h264_cabac_sig_inc(cat, i);
        let inc_sig = packed >> 8;
        let inc_last = packed & 0xFF;
        if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, sig_base + inc_sig) != 0 {
            if n_sig >= 0 && n_sig < sig_pos.len {
                sig_pos[n_sig] = i as! u8;
                n_sig += 1;
            }
            if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, last_base + inc_last) != 0 {
                return n_sig;
            }
        }
    }
    if n_sig >= 0 && n_sig < sig_pos.len {
        sig_pos[n_sig] = limit as! u8;
        n_sig += 1;
    }
    return n_sig;
}

checkfree fn h264_cabac_dec_signed_gt1_egk(
    range:     u32,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    num_gt1:   i32&,
) -> i64 {
    let mag = 14 + h264_cabac_dec_egk_suffix_local(range, offset, byte_pos, bits_left, overread, rbsp, 0);
    let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
    num_gt1 += 1;
    let val = mag + 1;
    let s = if sign != 0 { -val } else { val };
    return if s < -32768 { -32768 } else if s > 32767 { 32767 } else { s };
}

checkfree inline fn h264_cabac_clamp_i64(v: i64, lo: i64, hi: i64) -> i64 {
    return if v < lo { lo } else if v > hi { hi } else { v };
}

checkfree inline fn h264_cabac_dec_gt1_inbounds(
    abs_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cap1:      i64,
    num_gt1:   i64&,
) -> i64 {
    let cur_gt1:    i64 = num_gt1;
    let gt_clamped: i64 = h264_cabac_clamp_i64(cur_gt1, 0, cap1);
    let inc1:       i64 = 5 + gt_clamped;
    guard abs_ctx.len >= 10 && inc1 >= 5 && inc1 <= 9 else { return 0; }
    var mag: i64 = 1;
    while mag < 14 {
        if h264_cabac_dec_bin_tbl_inbounds(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc1) == 0 {
            break;
        }
        mag += 1;
    }
    if mag == 14 {
        var to = offset;
        var tbp = byte_pos;
        var tbl = bits_left;
        var tov = overread;
        var tngt = num_gt1 as! i32;
        let out = h264_cabac_dec_signed_gt1_egk(range, to, tbp, tbl, tov, rbsp, tngt);
        offset = to;
        byte_pos = tbp;
        bits_left = tbl;
        overread = tov;
        num_gt1 = tngt;
        return out;
    }
    let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
    num_gt1 += 1;
    let val = mag + 1;
    return if sign != 0 { -val } else { val };
}

checkfree inline fn h264_cabac_dec_signed_level_inbounds(
    abs_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cap1:      i64,
    num_eq1:   i64&,
    num_gt1:   i64&,
) -> i64 {
    guard abs_ctx.len >= 10 && cap1 >= 0 && cap1 <= 4 else {
        overread = true;
        return 0;
    }
    let inc0: i64 = if num_gt1 != 0 { 0 } else { h264_cabac_clamp_i64(1 + num_eq1, 1, 4) };
    guard inc0 >= 0 && inc0 <= 4 else { return 0; }
    if h264_cabac_dec_bin_tbl_inbounds(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc0) == 0 {
        let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
        num_eq1 += 1;
        return if sign != 0 { -1 } else { 1 };
    }
    return h264_cabac_dec_gt1_inbounds(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, cap1, num_gt1);
}

checkfree inline fn h264_cabac_dec_signed_gt1_raw(
    abs_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cap1:      i32,
    num_gt1:   i32&,
) -> i64 {
    guard abs_ctx.len >= 10 else {
        overread = true;
        return 0;
    }
    let gt_clamped: i64 = if num_gt1 > cap1 { cap1 } else { num_gt1 };
    let inc1:       i64 = 5 + gt_clamped;
    var mag: i32 = 1;
    while mag < 14 {
        if h264_cabac_dec_bin_raw(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc1) == 0 {
            break;
        }
        mag += 1;
    }
    if mag == 14 {
        return h264_cabac_dec_signed_gt1_egk(range, offset, byte_pos, bits_left, overread, rbsp, num_gt1);
    }
    let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
    num_gt1 += 1;
    let val = mag + 1;
    return if sign != 0 { -val } else { val };
}

checkfree inline fn h264_cabac_dec_signed_level_raw(
    abs_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cap1:      i32,
    num_eq1:   i32&,
    num_gt1:   i32&,
) -> i64 {
    guard abs_ctx.len >= 10 else {
        overread = true;
        return 0;
    }
    let inc0: i64 = if num_gt1 != 0 { 0 } else {
        let t: i64 = 1 + (num_eq1 as! i64);
        if t > 4 { 4 } else { t }
    };
    if h264_cabac_dec_bin_raw(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc0) == 0 {
        let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
        num_eq1 += 1;
        return if sign != 0 { -1 } else { 1 };
    }
    return h264_cabac_dec_signed_gt1_raw(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, cap1, num_gt1);
}

checkfree inline fn h264_cabac_dec_levels_pos_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    abs_base:  i64,
    cap1:      i32,
    sig_pos:   const u8[:],
    n_sig:     i64,
    scan:      i16[:],
    start_pos: i64,
) {
    guard ctx_arr.len >= 436 && abs_base >= 227 && abs_base <= 426 && n_sig >= 0 && n_sig <= sig_pos.len else {
        return;
    }
    let abs_ctx = ctx_arr[abs_base..(abs_base + 10)];
    guard abs_ctx.len >= 10 else { return; }
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { return; }
        let i:       i64 = sig_pos[rev];
        let dst_idx: i64 = start_pos + i;
        guard dst_idx >= 0 && dst_idx < scan.len else { return; }
        let signed_val = h264_cabac_dec_signed_level_raw(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, cap1, num_eq1, num_gt1,
        );
        scan[dst_idx] = signed_val as! i16;
    }
}

// Decodes coded_block_flag for `cat < 5` using cached local state.
checkfree inline fn h264_cabac_dec_cbf_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cat:       i64,
    cbf_inc:   i64,
) -> bool {
    guard cat >= 0 && cat < 5 && ctx_arr.len >= 436 else { return true; }
    let cbf_off: i64 = H264_CBF_CTX_OFF[cat];
    return h264_cabac_dec_bin_tbl_inbounds(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, 85 + cbf_off + cbf_inc) != 0;
}

// Decodes coded_block_flag for `cat < 5` using cached context index.
checkfree inline fn h264_cabac_dec_cbf(c: H264Cabac&, rbsp: const u8[:], cat: i64, cbf_inc: i64) -> bool {
    guard cat >= 0 && cat < 5 else { return true; }
    let cbf_off: i64 = H264_CBF_CTX_OFF[cat];
    return h264_cabac_dec_bin(c, rbsp, 85 + cbf_off + cbf_inc) != 0;
}

checkfree inline fn h264_cabac_dec_res_cat_i16_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    sig_base:  i64,
    last_base: i64,
    abs_base:  i64,
    cap1:      i32,
    sig_pos:   u8[:],
    scan:      i16[:],
    start_pos: i64,
) -> i64 {
    let n_sig = h264_cabac_dec_sig_pos_local(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp,
        cat, max_coeff, sig_base, last_base, sig_pos,
    );
    var last_idx: i64 = 0;
    if n_sig > 0 && n_sig <= sig_pos.len {
        last_idx = sig_pos[n_sig - 1];
    }
    h264_cabac_dec_levels_pos_local(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp,
        abs_base, cap1, sig_pos, n_sig, scan, start_pos,
    );
    return last_idx;
}

checkfree inline fn h264_cabac_dec_res_cat_i16(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    sig_base:  i64,
    last_base: i64,
    abs_base:  i64,
    cap1:      i32,
    sig_pos:   u8[:],
    scan:      i16[:],
    start_pos: i64,
) -> i64 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let last_idx = h264_cabac_dec_res_cat_i16_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp,
        cat, max_coeff, sig_base, last_base, abs_base, cap1, sig_pos, scan, start_pos,
    );
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return last_idx;
}

const H264_RES_SIG_BASE:  i64[6] = [105, 120, 134, 149, 152, 402];
const H264_RES_LAST_BASE: i64[6] = [166, 181, 195, 210, 213, 417];
const H264_RES_ABS_BASE:  i64[6] = [227, 237, 247, 257, 266, 426];

// Decodes CABAC residual coefficients (after CBF=1) directly into `scan[start_pos ..]`
// and returns the last significant coefficient index `0..max_coeff-1`.
checkfree fn h264_cabac_dec_residual_coded_i16(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    scan:      i16[:],
    start_pos: i64,
) -> i64 {
    guard cat >= 0 && cat <= 5 && max_coeff > 0 && max_coeff <= 64 else { return -1; }
    guard start_pos >= 0 && start_pos + max_coeff <= scan.len else { return -1; }
    if cat == 5 {
        return h264_cabac_dec_res_cat_i16(c, rbsp, 5, 64, 402, 417, 426, 4, c.sig_pos64[..], scan, start_pos);
    }
    guard max_coeff <= 16 else { return -1; }
    var sig_pos16: u8[16] = [0; 16];
    let sig_b:  i64 = H264_RES_SIG_BASE[cat];
    let last_b: i64 = H264_RES_LAST_BASE[cat];
    let abs_b:  i64 = H264_RES_ABS_BASE[cat];
    let cap1:   i32 = if cat == 3 { 3 } else { 4 };
    return h264_cabac_dec_res_cat_i16(c, rbsp, cat, max_coeff, sig_b, last_b, abs_b, cap1, sig_pos16[..], scan, start_pos);
}

checkfree inline fn h264_cabac_dec_sig_pack_4x4(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    limit:     i64,
    sig_base:  i64,
    last_base: i64,
    sig_pack:  u64&,
) -> i64 {
    guard ctx_arr.len >= 436 && limit >= 0 && limit <= 15 else { return 0; }
    guard sig_base >= 105 && sig_base <= 152 && last_base == sig_base + 61 else { return 0; }
    let sl_end = sig_base + 61 + limit;
    guard sl_end <= 436 else { return 0; }
    let sl_ctx = ctx_arr[sig_base..sl_end];
    guard sl_ctx.len >= 61 + limit else { return 0; }
    var pack = 0 as! u64;
    var n_sig: i64 = 0;
    for i in limit {
        if h264_cabac_dec_bin_tbl_inbounds(sl_ctx, range, offset, byte_pos, bits_left, overread, rbsp, i) != 0 {
            pack = (pack << 4) | (i as! u64);
            n_sig += 1;
            if h264_cabac_dec_bin_tbl_inbounds(sl_ctx, range, offset, byte_pos, bits_left, overread, rbsp, i + 61) != 0 {
                sig_pack = pack;
                return n_sig;
            }
        }
    }
    sig_pack = (pack << 4) | (limit as! u64);
    return n_sig + 1;
}

checkfree inline fn h264_cabac_dec_dequant_levels_4x4_pack(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    abs_base:  i64,
    sig_pack:  u64,
    n_sig:     i64,
    sp:        i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    scaled:    i32[:],
) {
    guard ctx_arr.len >= 436 && abs_base >= 227 && abs_base <= 266 else { return; }
    guard sp >= 0 && sp <= 1 && dq_pack.len >= 16 && scaled.len >= 16 else { return; }
    let abs_ctx = ctx_arr[abs_base..(abs_base + 10)];
    guard abs_ctx.len >= 10 else { return; }
    var pack = sig_pack;
    var num_eq1: i64 = 0;
    var num_gt1: i64 = 0;
    let sh_u = shift_sub as! u32;
    for _k in n_sig {
        let idx: i64 = (pack & 0xF) as! i64;
        pack >>= 4;
        let signed_val = h264_cabac_dec_signed_level_inbounds(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 4, num_eq1, num_gt1,
        );
        let sk = (sp + idx) & 15;
        let p:    i64 = dq_pack[sk];
        let rpos: i64 = p & 15;
        let mul:  i64 = p >> 4;
        let q:    i64 = (signed_val * mul + round_add) >> sh_u;
        scaled[rpos] = q as! i32;
    }
}

// Decodes 2x2 chroma DC CABAC significance map + signed levels (`cat == 3`).
// Returns -1 on overread, 0 if DC0-only (value in `c0`), or 1 for 2x2 Hadamard on `c0..c3`.
checkfree fn h264_cabac_dec_chroma_dc_levels(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    c0:        i32&,
    c1:        i32&,
    c2:        i32&,
    c3:        i32&,
) -> i64 {
    guard ctx_arr.len >= 436 else { return -1; }
    var r = range;
    var off = h264_cabac_pack_sent(offset, bits_left, overread);
    var bp = byte_pos;
    var sig_pack = 0 as! u64;
    let n_sig = h264_cabac_dec_sig_pack_4x4_bp(ctx_arr, r, off, bp, rbsp, 3, 149, sig_pack);
    let abs_ctx = ctx_arr[257..267];
    guard abs_ctx.len >= 10 else {
        range = r;
        byte_pos = bp;
        h264_cabac_unpack_sent(off, offset, bits_left, overread);
        return -1;
    }
    var num_eq1: i64 = 0;
    var num_gt1: i64 = 0;
    if n_sig == 1 && sig_pack == 0 {
        let sv = h264_cabac_dec_signed_level_bp(abs_ctx, r, off, bp, rbsp, 3, num_eq1, num_gt1);
        range = r;
        byte_pos = bp;
        h264_cabac_unpack_sent(off, offset, bits_left, overread);
        if overread { return -1; }
        c0 = sv as! i32;
        return 0;
    }
    var v0: i32 = 0;
    var v1: i32 = 0;
    var v2: i32 = 0;
    var v3: i32 = 0;
    var pack = sig_pack;
    for _k in n_sig {
        let idx: i64 = (pack & 0xF) as! i64;
        pack >>= 4;
        let sv = h264_cabac_dec_signed_level_bp(abs_ctx, r, off, bp, rbsp, 3, num_eq1, num_gt1) as! i32;
        if idx == 0 { v0 = sv; } else if idx == 1 { v1 = sv; } else if idx == 2 { v2 = sv; } else if idx == 3 { v3 = sv; }
    }
    range = r;
    byte_pos = bp;
    h264_cabac_unpack_sent(off, offset, bits_left, overread);
    if overread { return -1; }
    c0 = v0;
    c1 = v1;
    c2 = v2;
    c3 = v3;
    return 1;
}

checkfree inline fn h264_cabac_push_sig_pos(sig_pos: u8[:], n_sig: i64&, pos: i64) {
    let n = n_sig;
    if n >= 0 && n < 64 && n < sig_pos.len {
        sig_pos[n] = pos as! u8;
        n_sig = n + 1;
    }
}

checkfree inline fn h264_cabac_dec_sig_pos_8x8(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    sig_pos:   u8[:],
) -> i64 {
    guard ctx_arr.len >= 436 && sig_pos.len >= 64 else { return 0; }
    let sig_ctx = ctx_arr[402..417];
    let last_ctx = ctx_arr[417..432];
    guard sig_ctx.len >= 15 && last_ctx.len >= 15 else { return 0; }
    var n_sig: i64 = 0;
    for i in 63 {
        let inc_sig:  i64 = H264_SIG_8X8_INC[i];
        let inc_last: i64 = H264_LAST_8X8_INC[i];
        guard inc_sig >= 0 && inc_sig < 15 && inc_last >= 0 && inc_last < 15 else { return n_sig; }
        if h264_cabac_dec_bin_tbl_inbounds(sig_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc_sig) != 0 {
            h264_cabac_push_sig_pos(sig_pos, n_sig, i);
            if h264_cabac_dec_bin_tbl_inbounds(last_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc_last) != 0 {
                return n_sig;
            }
        }
    }
    h264_cabac_push_sig_pos(sig_pos, n_sig, 63);
    return n_sig;
}

checkfree inline fn h264_cabac_dec_dequant_levels_8x8(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    sig_pos:   const u8[:],
    n_sig:     i64,
    rem_base:  i64,
    qp_per:    i32,
    ws_arr:    const u8[:],
    scaled:    i32[:],
) {
    guard ctx_arr.len >= 436 && n_sig >= 0 && n_sig <= sig_pos.len else { return; }
    guard rem_base >= 0 && rem_base <= 30 && ws_arr.len >= 64 && scaled.len >= 64 else { return; }
    let abs_ctx = ctx_arr[426..436];
    guard abs_ctx.len >= 10 else { return; }
    var num_eq1: i64 = 0;
    var num_gt1: i64 = 0;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { return; }
        let idx: i64 = sig_pos[rev];
        let signed_val = h264_cabac_dec_signed_level_inbounds(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 4, num_eq1, num_gt1,
        );
        h264_cabac_dequant_8x8_coeff(signed_val, idx, rem_base, qp_per, ws_arr, scaled);
    }
}

checkfree inline fn h264_cabac_dec_dequant_levels_8x8_pack(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    sig_pos:   const u8[:],
    n_sig:     i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    scaled:    i32[:],
) {
    guard ctx_arr.len >= 436 && n_sig >= 0 && n_sig <= sig_pos.len else { return; }
    guard dq_pack.len >= 64 && scaled.len >= 64 else { return; }
    let abs_ctx = ctx_arr[426..436];
    guard abs_ctx.len >= 10 else { return; }
    var num_eq1: i64 = 0;
    var num_gt1: i64 = 0;
    let sh_u = shift_sub as! u32;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { return; }
        let idx: i64 = sig_pos[rev];
        guard idx >= 0 && idx < 64 else { return; }
        let signed_val = h264_cabac_dec_signed_level_inbounds(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 4, num_eq1, num_gt1,
        );
        let p:    i64 = dq_pack[idx];
        let rpos: i64 = p & 63;
        let mul:  i64 = p >> 6;
        scaled[rpos] = ((signed_val * mul + round_add) >> sh_u) as! i32;
    }
}

checkfree fn h264_cabac_dec_dequant_8x8_pack_local(
    ctx_arr:   u8[:],
    sig_pos64: u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    scaled:    i32[:],
) {
    var r = range;
    var off = h264_cabac_pack_sent(offset, bits_left, overread);
    var bp = byte_pos;
    let n_sig = h264_cabac_dec_sig_pos_8x8_bp(ctx_arr, r, off, bp, rbsp, sig_pos64);
    h264_cabac_dec_dequant_levels_8x8_pack_bp(
        ctx_arr, r, off, bp, rbsp, sig_pos64, n_sig, dq_pack, shift_sub, round_add, scaled,
    );
    range = r;
    byte_pos = bp;
    h264_cabac_unpack_sent(off, offset, bits_left, overread);
}

// Local-state CABAC residual decoding + sparse inverse quantization for 8x8 luma blocks (`cat == 5`).
checkfree inline fn h264_cabac_dec_dequant_8x8_local(
    ctx_arr:   u8[:],
    sig_pos64: u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    rem_base:  i64,
    qp_per:    i32,
    ws_arr:    const u8[:],
    scaled:    i32[:],
) {
    let n_sig = h264_cabac_dec_sig_pos_8x8(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, sig_pos64,
    );
    h264_cabac_dec_dequant_levels_8x8(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, sig_pos64, n_sig,
        rem_base, qp_per, ws_arr, scaled,
    );
}

// Fused CABAC residual decoding + sparse inverse quantization for 8x8 luma blocks (`cat == 5`).
checkfree fn h264_cabac_dec_dequant_8x8(
    c:      H264Cabac&,
    rbsp:   const u8[:],
    qp:     i32,
    ws_raw: const u8[:],
    scaled: i32[:],
) -> bool {
    guard qp >= 0 && qp <= 51 && scaled.len >= 64 else { return false; }
    let ws_arr = h264_cabac_ws_8x8(ws_raw);
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    h264_cabac_dec_dequant_8x8_local(
        c.ctx[..], c.sig_pos64[..], range, offset, byte_pos, bits_left, overread, rbsp,
        (qp % 6) * 6, qp / 6, ws_arr, scaled,
    );
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return !overread;
}

// Packs `bits_left` as a sentinel `1` bit at `47 - bits_left` inside `offset` (zeroed low bits when overread).
checkfree inline fn h264_cabac_pack_sent(offset: u64, bits_left: i32, overread: bool) -> u64 {
    if overread || bits_left < 0 || bits_left > 47 {
        return offset & 0xFFFF000000000000;
    }
    let sh = (47 - bits_left) as! u32;
    let mask = ((1 as! u64) << (sh + 1)) - 1;
    return (offset & ~mask) | ((1 as! u64) << sh);
}

const H264_CTZ64_TBL: i32[64] = [
    0, 1, 48, 2, 57, 49, 28, 3, 61, 58, 50, 42, 38, 29, 17, 4,
    62, 55, 59, 36, 53, 51, 43, 22, 45, 39, 33, 30, 24, 18, 12, 5,
    63, 47, 56, 27, 60, 41, 37, 16, 54, 35, 52, 21, 44, 32, 23, 11,
    46, 26, 40, 15, 34, 20, 31, 10, 25, 14, 19, 9, 13, 8, 7, 6,
];

// Extracts `(offset, bits_left, overread)` from sentinel-tagged `offset`.
checkfree inline fn h264_cabac_unpack_sent(
    sent_off:  u64,
    offset:    u64&,
    bits_left: i32&,
    overread:  bool&,
) {
    let s_pos = sent_off & 0x0000FFFFFFFFFFFF;
    if s_pos == 0 {
        offset = sent_off & 0xFFFF000000000000;
        bits_left = 0;
        overread = true;
        return;
    }
    let lowbit = s_pos & (0 - s_pos);
    let idx = (((lowbit * 0x03F79D71B4CB0A89) >> 58) & 63) as! i64;
    offset = sent_off ^ lowbit;
    bits_left = 47 - H264_CTZ64_TBL[idx];
    overread = false;
}

// Inline fast 4-byte RBSP refill triggered only when `(off as! u32) == 0` (sentinel at bit 32..47).
checkfree inline fn h264_cabac_refill_bp(off: u64&, bp: i64&, rbsp: const u8[:]) {
    let s_pos = off & 0x0000FFFFFFFFFFFF;
    if s_pos == 0 { return; }
    let lowbit = s_pos & (0 - s_pos);
    let p = bp;
    if rbsp.len >= 4 && p >= 0 && p <= rbsp.len - 4 {
        let w4 = ((rbsp[p] as! u64) << 24)
            | ((rbsp[p + 1] as! u64) << 16)
            | ((rbsp[p + 2] as! u64) << 8)
            | rbsp[p + 3];
        off = (off ^ lowbit) | (w4 * (lowbit >> 31)) | (lowbit >> 32);
        bp = p + 4;
        return;
    }
    if p >= 0 && p < rbsp.len {
        var cur_low = lowbit;
        var acc = off ^ lowbit;
        var cur_bp = p;
        for _ in 4 {
            if cur_bp < 0 || cur_bp >= rbsp.len || cur_low < 0x1000000 { break; }
            let b: u64 = rbsp[cur_bp];
            acc |= b * (cur_low >> 7);
            cur_low >>= 8;
            cur_bp += 1;
        }
        off = acc | cur_low;
        bp = cur_bp;
    }
}

checkfree inline fn h264_cabac_dec_bin_bp(
    ctx_arr: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
    idx:     i64,
) -> i32 {
    guard idx >= 0 && idx < ctx_arr.len else { return 0; }
    let c: u64 = ctx_arr[idx];
    let st = (c & 127) as! i64;
    let q = ((r & 0xC0) << 1) as! i64;
    let p = H264_CABAC_PACK[q + st];
    let lps = p & 0xFF;
    let r_mps = r - lps;
    let off_hi = (off >> 48) as! u32;
    if off_hi < r_mps {
        ctx_arr[idx] = (p >> 16) as! u8;
        if r_mps < 256 {
            r = r_mps << 1;
            off <<= 1;
            if (off as! u32) == 0 { h264_cabac_refill_bp(off, bp, rbsp); }
        } else {
            r = r_mps;
        }
        return (c & 1) as! i32;
    }
    ctx_arr[idx] = (p >> 24) as! u8;
    let sh = (p >> 8) & 15;
    r = lps << sh;
    off = (off - ((r_mps as! u64) << 48)) << sh;
    if (off as! u32) == 0 { h264_cabac_refill_bp(off, bp, rbsp); }
    return ((c ^ 1) & 1) as! i32;
}

checkfree inline fn h264_cabac_dec_bin_bl_bp(
    ctx_arr: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
    idx:     i64,
) -> i32 {
    guard idx >= 0 && idx < ctx_arr.len else { return 0; }
    let c: u64 = ctx_arr[idx];
    let st = (c & 127) as! i64;
    let q = ((r & 0xC0) << 1) as! i64;
    let p = H264_CABAC_PACK[q + st];
    let lps = p & 0xFF;
    let r_mps = r - lps;
    let off_hi = (off >> 48) as! u32;
    let lps_m = (((r_mps as! i32) - 1 - (off_hi as! i32)) >> 31) as! u32;
    let next_st = if lps_m == 0 { p >> 16 } else { p >> 24 };
    ctx_arr[idx] = next_st as! u8;
    let mps_sh = ((((r_mps as! i32) - 256) >> 31) as! u32) & 1;
    let lps_sh = (p >> 8) & 15;
    let sh = (mps_sh ^ ((mps_sh ^ lps_sh) & lps_m)) & 31;
    let r_base = r_mps ^ ((r_mps ^ lps) & lps_m);
    let sub = ((r_mps & lps_m) as! u64) << 48;
    r = r_base << sh;
    off = (off - sub) << sh;
    if (off as! u32) == 0 { h264_cabac_refill_bp(off, bp, rbsp); }
    return ((c ^ lps_m) & 1) as! i32;
}

checkfree inline fn h264_cabac_dec_bypass_bp(r: u32, off: u64&, bp: i64&, rbsp: const u8[:]) -> i32 {
    off <<= 1;
    let r64 = (r as! u64) << 48;
    let diff: i32 = ((off >> 48) as! i32) - (r as! i32);
    let ge_m: i32 = ~(diff >> 31);
    off -= r64 & (ge_m as! u64);
    if (off as! u32) == 0 { h264_cabac_refill_bp(off, bp, rbsp); }
    return ge_m & 1;
}

checkfree inline fn h264_cabac_dec_eg0_level_bp(r: u32, off: u64&, bp: i64&, rbsp: const u8[:]) -> i32 {
    var pfx: i32 = 0;
    for _ in 25 {
        if h264_cabac_dec_bypass_bp(r, off, bp, rbsp) == 0 { break; }
        pfx += 1;
        if pfx > 24 || (off & 0x0000FFFFFFFFFFFF) == 0 { return 0; }
    }
    var suf: i32 = 0;
    for _ in 0..pfx {
        let b = h264_cabac_dec_bypass_bp(r, off, bp, rbsp);
        suf = (suf << 1) | b;
    }
    return ((1 << (pfx as! u32)) - 1) + suf;
}

checkfree inline fn h264_cabac_dec_gt1_bp(
    abs_ctx: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
    max_gt1: i64,
    num_gt1: i64&,
) -> i64 {
    let cur_gt1: i64 = num_gt1;
    let inc1 = 5 + h264_cabac_clamp_i64(cur_gt1, 0, max_gt1);
    var abs_m1: i32 = 1;
    for _ in 13 {
        if h264_cabac_dec_bin_bl_bp(abs_ctx, r, off, bp, rbsp, inc1) == 0 { break; }
        abs_m1 += 1;
    }
    var mag: i32 = abs_m1 + 1;
    if abs_m1 >= 14 {
        mag = 15 + h264_cabac_dec_eg0_level_bp(r, off, bp, rbsp);
    }
    let sign = h264_cabac_dec_bypass_bp(r, off, bp, rbsp);
    num_gt1 += 1;
    let sm:   i64 = 0 - (sign as! i64);
    let sval: i64 = (mag ^ sm) - sm;
    return h264_cabac_clamp_i64(sval, -32768, 32767);
}

checkfree inline fn h264_cabac_dec_signed_level_bp(
    abs_ctx: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
    max_gt1: i64,
    num_eq1: i64&,
    num_gt1: i64&,
) -> i64 {
    guard abs_ctx.len >= 10 else { return 0; }
    let inc0 = if num_gt1 != 0 { 0 } else { h264_cabac_clamp_i64(1 + num_eq1, 1, 4) };
    if h264_cabac_dec_bin_bl_bp(abs_ctx, r, off, bp, rbsp, inc0) == 0 {
        num_eq1 += 1;
        let sign = h264_cabac_dec_bypass_bp(r, off, bp, rbsp);
        return 1 - (sign << 1);
    }
    return h264_cabac_dec_gt1_bp(abs_ctx, r, off, bp, rbsp, max_gt1, num_gt1);
}

checkfree inline fn h264_cabac_dec_signed_level4_bp(
    abs_ctx: u8[:],
    r:       u32&,
    off:     u64&,
    bp:      i64&,
    rbsp:    const u8[:],
    num_eq1: i64&,
    num_gt1: i64&,
) -> i64 {
    return h264_cabac_dec_signed_level_bp(abs_ctx, r, off, bp, rbsp, 4, num_eq1, num_gt1);
}

// Separate register-clean significant-coeff map decoder for 4x4 blocks (`last_b == sig_b + 61`).
checkfree fn h264_cabac_dec_sig_pack_4x4_bp(
    ctx_arr:  u8[:],
    range:    u32&,
    offset:   u64&,
    byte_pos: i64&,
    rbsp:     const u8[:],
    limit:    i64,
    sig_b:    i64,
    sig_pack: u64&,
) -> i64 {
    let sl_end = sig_b + 76;
    guard ctx_arr.len >= 436 && sig_b >= 0 && sig_b <= sl_end && sl_end <= ctx_arr.len
        && limit >= 0 && limit <= 15 else {
        return 0;
    }
    let sl = ctx_arr[sig_b..sl_end];
    guard sl.len >= 76 else { return 0; }
    var r = range;
    var off = offset;
    var bp = byte_pos;
    var spack = 0 as! u64;
    var n_sig: i64 = 0;
    var ended = false;
    for i in limit {
        if h264_cabac_dec_bin_bl_bp(sl, r, off, bp, rbsp, i) != 0 {
            spack = (spack << 4) | (i as! u64);
            n_sig += 1;
            if h264_cabac_dec_bin_bl_bp(sl, r, off, bp, rbsp, i + 61) != 0 {
                ended = true;
                break;
            }
        }
    }
    if !ended {
        spack = (spack << 4) | (limit as! u64);
        n_sig += 1;
    }
    range = r;
    offset = off;
    byte_pos = bp;
    sig_pack = spack;
    return n_sig;
}

checkfree inline fn h264_cabac_dequant_level4_bp(
    abs_ctx:   u8[:],
    r:         u32&,
    off:       u64&,
    bp:        i64&,
    rbsp:      const u8[:],
    mul:       i64,
    round_add: i64,
    sh_u:      u32,
    num_eq1:   i64&,
    num_gt1:   i64&,
) -> i32 {
    guard abs_ctx.len >= 10 else { return 0; }
    let inc0 = if num_gt1 != 0 { 0 } else { h264_cabac_clamp_i64(1 + num_eq1, 1, 4) };
    if h264_cabac_dec_bin_bl_bp(abs_ctx, r, off, bp, rbsp, inc0) == 0 {
        num_eq1 += 1;
        let sm:   i64 = 0 - (h264_cabac_dec_bypass_bp(r, off, bp, rbsp) as! i64);
        let smul: i64 = (mul ^ sm) - sm;
        return ((smul + round_add) >> sh_u) as! i32;
    }
    let sval = h264_cabac_dec_gt1_bp(abs_ctx, r, off, bp, rbsp, 4, num_gt1);
    return ((sval * mul + round_add) >> sh_u) as! i32;
}

// Separate register-clean residual level + sparse inverse-quant loop for 4x4 blocks.
checkfree fn h264_cabac_dec_dequant_levels_4x4_bp(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    rbsp:      const u8[:],
    abs_b:     i64,
    sig_pack:  u64,
    n_sig:     i64,
    sp:        i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    scaled:    i32[:],
) {
    let abs_end = abs_b + 10;
    guard ctx_arr.len >= 436 && abs_b >= 227 && abs_b <= abs_end && abs_end <= ctx_arr.len
        && n_sig >= 0 && n_sig <= 16 && dq_pack.len >= 16 && scaled.len >= 16 else {
        return;
    }
    let abs_ctx = ctx_arr[abs_b..abs_end];
    guard abs_ctx.len >= 10 else { return; }
    var r = range;
    var off = offset;
    var bp = byte_pos;
    var spack = sig_pack;
    var num_eq1: i64 = 0;
    var num_gt1: i64 = 0;
    let sh_u = shift_sub as! u32;
    for _ in n_sig {
        let idx = ((spack as! i64) + sp) & 15;
        spack >>= 4;
        let p: i64 = dq_pack[idx];
        let rpos = p & 15;
        let mul = p >> 4;
        scaled[rpos] = h264_cabac_dequant_level4_bp(
            abs_ctx, r, off, bp, rbsp, mul, round_add, sh_u, num_eq1, num_gt1,
        );
    }
    range = r;
    offset = off;
    byte_pos = bp;
}

checkfree fn h264_cabac_dec_sig_pos_8x8_bp(
    ctx_arr:  u8[:],
    range:    u32&,
    offset:   u64&,
    byte_pos: i64&,
    rbsp:     const u8[:],
    sig_pos:  u8[:],
) -> i64 {
    guard ctx_arr.len >= 436 && sig_pos.len >= 64 else { return 0; }
    let sl = ctx_arr[402..432];
    guard sl.len >= 30 else { return 0; }
    var r = range;
    var off = offset;
    var bp = byte_pos;
    var n_sig: i64 = 0;
    for i in 63 {
        let inc_sig:  i64 = H264_SIG_8X8_INC[i];
        let inc_last: i64 = H264_LAST_8X8_INC[i];
        guard inc_sig >= 0 && inc_sig < 15 && inc_last >= 0 && inc_last < 15 else {
            range = r;
            offset = off;
            byte_pos = bp;
            return n_sig;
        }
        if h264_cabac_dec_bin_bl_bp(sl, r, off, bp, rbsp, inc_sig) != 0 {
            if n_sig < 64 {
                sig_pos[n_sig] = i as! u8;
                n_sig += 1;
            }
            if h264_cabac_dec_bin_bl_bp(sl, r, off, bp, rbsp, 15 + inc_last) != 0 {
                range = r;
                offset = off;
                byte_pos = bp;
                return n_sig;
            }
        }
    }
    if n_sig < 64 {
        sig_pos[n_sig] = 63;
        n_sig += 1;
    }
    range = r;
    offset = off;
    byte_pos = bp;
    return n_sig;
}

checkfree fn h264_cabac_dec_dequant_levels_8x8_pack_bp(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    rbsp:      const u8[:],
    sig_pos:   const u8[:],
    n_sig:     i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    scaled:    i32[:],
) {
    guard ctx_arr.len >= 436 && n_sig >= 0 && n_sig <= sig_pos.len
        && dq_pack.len >= 64 && scaled.len >= 64 else {
        return;
    }
    let abs_ctx = ctx_arr[426..436];
    guard abs_ctx.len >= 10 else { return; }
    var r = range;
    var off = offset;
    var bp = byte_pos;
    var num_eq1: i64 = 0;
    var num_gt1: i64 = 0;
    let sh_u = shift_sub as! u32;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { break; }
        let idx: i64 = sig_pos[rev];
        guard idx >= 0 && idx < 64 else { break; }
        let p:    i64 = dq_pack[idx];
        let rpos: i64 = p & 63;
        let mul:  i64 = p >> 6;
        scaled[rpos] = h264_cabac_dequant_level4_bp(
            abs_ctx, r, off, bp, rbsp, mul, round_add, sh_u, num_eq1, num_gt1,
        );
    }
    range = r;
    offset = off;
    byte_pos = bp;
}
