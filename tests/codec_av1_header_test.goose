// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 header tests ok

import kometa_video from "..";

fn test_seq_and_frame_headers() {
    // Packet 0 prefix from libaom-av1 32x32 clip: TD + SEQ_HDR (10 bytes payload)
    const PKT0_PREFIX: u8[14] = [0x12, 0x00, 0x0a, 0x0a, 0x00, 0x00, 0x00, 0x02, 0x27, 0xfe, 0x6d, 0x7c, 0x80, 0x20];
    let td = kometa_video::av1_parse_obu_header(PKT0_PREFIX[..], 0);
    assert(td.ok && td.obu_type == kometa_video::AV1_OBU_TD && td.payload_end == 2);

    let sh_obu = kometa_video::av1_parse_obu_header(PKT0_PREFIX[..], td.payload_end);
    assert(sh_obu.ok && sh_obu.obu_type == kometa_video::AV1_OBU_SEQ_HDR && sh_obu.payload_end == 14);

    var seq = kometa_video::Av1SequenceHeader {};
    assert(kometa_video::av1_parse_sequence_header(seq, PKT0_PREFIX[sh_obu.payload_start..sh_obu.payload_end]));
    assert(seq.valid && seq.profile == 0 && seq.max_width == 32 && seq.max_height == 32);
    assert(seq.bit_depth == 8 && !seq.monochrome && seq.ss_hor == 1 && seq.ss_ver == 1);
    assert(seq.cdef && !seq.sb128);

    // Populate reference slot 0 as valid keyframe meta, then parse inter packet 1 (21 bytes)
    const PKT1: u8[21] = [
        0x12, 0x00, 0x32, 0x11, 0x33, 0x01, 0xe0, 0x40, 0x00, 0x00, 0x06,
        0x89, 0x80, 0x00, 0x02, 0x00, 0x00, 0x20, 0x00, 0x8c, 0x70,
    ];
    var refs: kometa_video::Av1RefMeta[8] = [kometa_video::Av1RefMeta {}; 8];
    for r in 8 {
        refs[r].valid = true;
        refs[r].width = 32;
        refs[r].height = 32;
        refs[r].render_width = 32;
        refs[r].render_height = 32;
    }

    let o1 = kometa_video::av1_parse_obu_header(PKT1[..], 2);
    assert(o1.ok && o1.obu_type == kometa_video::AV1_OBU_FRAME && o1.payload_end == 21);
    let pay = PKT1[o1.payload_start..o1.payload_end];
    var br = kometa_video::Av1BitReader {};
    kometa_video::av1_br_init(br);
    var hdr = kometa_video::Av1FrameHeader {};
    assert(kometa_video::av1_parse_frame_header(seq, hdr, refs[..], br, pay, o1.temporal_id, o1.spatial_id));
    assert(hdr.frame_type == kometa_video::AV1_FRAME_INTER && hdr.show_frame);
    assert(hdr.width[0] == 32 && hdr.height == 32 && hdr.tiling.cols == 1 && hdr.tiling.rows == 1);
    assert(kometa_video::av1_parse_tile_group_hdr(hdr, br, pay));
    let consumed_bytes = br.bit_pos >> 3;
    assert(consumed_bytes > 0 && consumed_bytes < pay.len);
}

fn test_cdf_initialization_and_end_update() {
    var cdf_src = kometa_video::Av1CdfContext {};
    var cdf_dst = kometa_video::Av1CdfContext {};
    kometa_video::av1_cdf_init_static(cdf_src, 32);
    assert(cdf_src.m_y_mode[0] > 0 && cdf_src.coef_skip[0] > 0);
    cdf_src.coef_skip[1] = 25;
    cdf_src.m_newmv_mode[1] = 17;
    kometa_video::av1_cdf_end_update(cdf_dst, cdf_src, false);
    assert(cdf_dst.coef_skip[1] == 0 && cdf_dst.m_newmv_mode[1] == 0);
}

var g_dec:  kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_work: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_rf:   kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_wm:   kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_lr:   kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_frm:  kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

fn hex_nibble(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    if ch >= 'A' && ch <= 'F' { return ch - 'A' + 10; }
    return 0;
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    let pairs = hex.len / 2;
    for i in pairs {
        let hi = hex_nibble(hex[i * 2]);
        let lo = hex_nibble(hex[i * 2 + 1]);
        out.push((hi << 4) | lo);
    }
}

fn push_leb128(out: u8[>..]&, val: u64) {
    var v = val;
    while true {
        let byte = (v & 0x7f) as! u8;
        v >>= 7;
        if v == 0 {
            out.push(byte);
            break;
        }
        out.push(byte | 0x80);
    }
}

fn push_leb128_span(out: u8[>..]&, payload: const u8[:]) {
    push_leb128(out, payload.len as! u64);
    for i in payload.len { out.push(payload[i]); }
}

fn push_annexb_obu(out: u8[>..]&, obu_type: i32, payload: const u8[:]) {
    let hdr = ((obu_type & 0x0f) << 3) as! u8;
    push_leb128(out, (1 + payload.len) as! u64);
    out.push(hdr);
    for i in payload.len { out.push(payload[i]); }
}

fn test_obu_metadata_padding_and_annexb() {
    // 1. has_length == false single OBU payload runs to buffer end (with and without extension)
    const SEQ_NO_LEN: u8[11] = [0x08, 0x00, 0x00, 0x00, 0x02, 0x27, 0xfe, 0x6d, 0x7c, 0x80, 0x20];
    let no_len = kometa_video::av1_parse_obu_header(SEQ_NO_LEN[..], 0);
    assert(no_len.ok && !no_len.has_length && !no_len.has_extension);
    assert(no_len.obu_type == kometa_video::AV1_OBU_SEQ_HDR);
    assert(no_len.payload_start == 1 && no_len.payload_end == 11);
    var seq_nl = kometa_video::Av1SequenceHeader {};
    assert(kometa_video::av1_parse_sequence_header(seq_nl, SEQ_NO_LEN[no_len.payload_start..no_len.payload_end]));
    assert(seq_nl.valid && seq_nl.max_width == 32 && seq_nl.max_height == 32);

    const EXT_NO_LEN: u8[4] = [0x14, 0x48, 0xaa, 0xbb];
    let ext_o = kometa_video::av1_parse_obu_header(EXT_NO_LEN[..], 0);
    assert(ext_o.ok && ext_o.has_extension && !ext_o.has_length);
    assert(ext_o.obu_type == kometa_video::AV1_OBU_TD && ext_o.temporal_id == 2 && ext_o.spatial_id == 1);
    assert(ext_o.payload_start == 2 && ext_o.payload_end == 4);
    const TRUNC_EXT: u8[1] = [0x14];
    assert(!kometa_video::av1_parse_obu_header(TRUNC_EXT[..], 0).ok);

    // 2. Synthetic Annex-B TU: tu_size -> fu_size -> obu_length + obu_has_size_field=0
    var syn_fu: u8[>..] = [];
    const EMPTY_PAY: u8[0] = [];
    const META_PAY:  u8[3] = [0x04, 0xaa, 0xbb];
    const PAD_PAY:   u8[2] = [0x00, 0x00];
    push_annexb_obu(syn_fu, kometa_video::AV1_OBU_TD, EMPTY_PAY[..]);
    push_annexb_obu(syn_fu, kometa_video::AV1_OBU_METADATA, META_PAY[..]);
    push_annexb_obu(syn_fu, kometa_video::AV1_OBU_PADDING, PAD_PAY[..]);
    var syn_tu_body: u8[>..] = [];
    push_leb128_span(syn_tu_body, syn_fu[..]);
    var syn_tu: u8[>..] = [];
    push_leb128_span(syn_tu, syn_tu_body[..]);

    var tu_pos: i64 = 0;
    let tu_start, tu_end, ok_tu = kometa_video::av1_parse_annexb_tu_size(syn_tu[..], tu_pos);
    assert(ok_tu && tu_start == 1 && tu_end == syn_tu.len && tu_pos == tu_end);

    var fu_pos = tu_start;
    let fu_start, fu_end, ok_fu = kometa_video::av1_next_annexb_frame(syn_tu[..], fu_pos, tu_end);
    assert(ok_fu && fu_start == 2 && fu_end == tu_end && fu_pos == fu_end);

    var obu_pos = fu_start;
    let o_td = kometa_video::av1_next_annexb_obu(syn_tu[..], obu_pos, fu_end);
    assert(o_td.ok && !o_td.has_length && o_td.obu_type == kometa_video::AV1_OBU_TD);
    assert(o_td.payload_start == o_td.payload_end);

    let o_meta = kometa_video::av1_next_annexb_obu(syn_tu[..], obu_pos, fu_end);
    assert(o_meta.ok && !o_meta.has_length && o_meta.obu_type == kometa_video::AV1_OBU_METADATA);
    assert(o_meta.payload_end - o_meta.payload_start == 3);

    let o_pad = kometa_video::av1_next_annexb_obu(syn_tu[..], obu_pos, fu_end);
    assert(o_pad.ok && !o_pad.has_length && o_pad.obu_type == kometa_video::AV1_OBU_PADDING);
    assert(o_pad.payload_end - o_pad.payload_start == 2 && obu_pos == fu_end);

    // Zero / truncated Annex-B size rejections
    const ZERO_TU:  u8[3] = [0x00, 0x01, 0x10];
    const TRUNC_TU: u8[3] = [0x0a, 0x01, 0x10];
    const BAD_LEB:  u8[1] = [0x80];
    var bad_pos: i64 = 0;
    let _, _, ztu_ok = kometa_video::av1_parse_annexb_tu_size(ZERO_TU[..], bad_pos);
    assert(!ztu_ok);
    bad_pos = 0;
    let _, _, ttu_ok = kometa_video::av1_parse_annexb_tu_size(TRUNC_TU[..], bad_pos);
    assert(!ttu_ok);
    bad_pos = 0;
    let _, _, leb_ok = kometa_video::av1_parse_annexb_tu_size(BAD_LEB[..], bad_pos);
    assert(!leb_ok);

    const ZERO_FU:  u8[3] = [0x02, 0x00, 0x10];
    const TRUNC_FU: u8[4] = [0x03, 0x05, 0x01, 0x10];
    bad_pos = 1;
    let _, _, zfu_ok = kometa_video::av1_next_annexb_frame(ZERO_FU[..], bad_pos, 3);
    assert(!zfu_ok);
    bad_pos = 1;
    let _, _, tfu_ok = kometa_video::av1_next_annexb_frame(TRUNC_FU[..], bad_pos, 4);
    assert(!tfu_ok);

    const ZERO_OBU:  u8[2] = [0x00, 0x10];
    const TRUNC_OBU: u8[3] = [0x04, 0x10, 0x00];
    const BAD_HDR:   u8[2] = [0x01, 0x80];
    bad_pos = 0;
    assert(!kometa_video::av1_next_annexb_obu(ZERO_OBU[..], bad_pos, 2).ok);
    bad_pos = 0;
    assert(!kometa_video::av1_next_annexb_obu(TRUNC_OBU[..], bad_pos, 3).ok);
    bad_pos = 0;
    assert(!kometa_video::av1_next_annexb_obu(BAD_HDR[..], bad_pos, 2).ok);

    // 3. av1_decode_annexb_packet with keyframe OBUs from tests/codec_av1_test.goose + METADATA + PADDING
    var mono0: u8[>..] = [];
    hex_append(mono0, "12000a090000000227fe6d7c953280021000890104082c80cf0b34ffc7c93f96967910a5c71dd4d4856ecbebeb78061dd448e147423184463533653ef06c1221f1b63a086a2282ad990e0b4b29ef8bedfce0da3ec0ffe9306d5e");
    hex_append(mono0, "4c53801a99b8c9ede4037b34f187cc1b8a2dae14246bdc3c68bf2876fe37efe403c7b98222cd9924ab32a84a876f572611f87e1a6933bb7503fd22cb0531c04ba13337dd26f71625cc47283d54c432a4b6f6e74cdb6ee7635b1d");
    hex_append(mono0, "da0dceed2de819407275be984eaa116f65dfc3a64929c30bb99d9e249a800185cece13e539a95566a3feece9c31f40925fa0779dd17dad18440fa55ea9e36d7c0f1e44ebefbee9e07bbe6a64d5c325b1d9b5c6d6bb56feff2260");
    hex_append(mono0, "e8f8");

    var fu1: u8[>..] = [];
    push_annexb_obu(fu1, kometa_video::AV1_OBU_TD, EMPTY_PAY[..]);
    push_annexb_obu(fu1, kometa_video::AV1_OBU_SEQ_HDR, mono0[4..13]);
    push_annexb_obu(fu1, kometa_video::AV1_OBU_METADATA, META_PAY[..]);

    var fu2: u8[>..] = [];
    push_annexb_obu(fu2, kometa_video::AV1_OBU_FRAME, mono0[16..mono0.len]);
    const PAD3: u8[3] = [0x11, 0x22, 0x33];
    push_annexb_obu(fu2, kometa_video::AV1_OBU_PADDING, PAD3[..]);

    var tu_body: u8[>..] = [];
    push_leb128_span(tu_body, fu1[..]);
    push_leb128_span(tu_body, fu2[..]);
    var annexb_pkt: u8[>..] = [];
    push_leb128_span(annexb_pkt, tu_body[..]);

    kometa_video::av1_init(g_dec, g_work, g_rf, g_wm, g_lr);
    let dec_err = kometa_video::av1_decode_annexb_packet(g_dec, g_work, g_rf, g_wm, g_lr, annexb_pkt[..], g_frm);
    assert(kometa_video::ok(dec_err));
    assert(g_dec.last_shown && g_dec.frame_cnt == 1);
    assert(g_frm.is_valid() && g_frm.keyframe);
    assert(g_frm.width == 32 && g_frm.height == 32);
    assert(g_frm.render_width == 32 && g_frm.render_height == 32);
    assert(g_frm.format == kometa_video::PixelFormat.Gray8);
    assert(g_frm.y_data.len > 0);
    var nonzero = false;
    for r in g_frm.height {
        let row = r * g_frm.y_stride;
        for c in g_frm.width {
            if g_frm.y_data[row + c] != 0 { nonzero = true; }
        }
    }
    assert(nonzero);

    // Invalid metadata LEB128 inside Annex-B fails cleanly
    const BAD_META_ANNEXB: u8[5] = [0x04, 0x03, 0x02, 0x28, 0x80];
    assert(
        kometa_video::av1_decode_annexb_packet(
            g_dec, g_work, g_rf, g_wm, g_lr, BAD_META_ANNEXB[..], g_frm,
        ) == kometa_video::VideoError.CorruptedBitstream,
    );
}

fn main() {
    test_seq_and_frame_headers();
    test_cdf_initialization_and_end_update();
    test_obu_metadata_padding_and_annexb();
    print("codec av1 header tests ok\n");
}
