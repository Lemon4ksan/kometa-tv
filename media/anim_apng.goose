// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// PNG / APNG animated image demuxer and frame compositor.
namespace kometa_tv;

const PNG_TAG_IHDR:        u32 = 0x49484452;
const PNG_TAG_PLTE:        u32 = 0x504C5445;
const PNG_TAG_TRNS:        u32 = 0x74524E53;
const PNG_TAG_ACTL:        u32 = 0x6163544C;
const PNG_TAG_FCTL:        u32 = 0x6663544C;
const PNG_TAG_IDAT:        u32 = 0x49444154;
const PNG_TAG_FDAT:        u32 = 0x66644154;
const PNG_TAG_IEND:        u32 = 0x49454E44;
const APNG_MAX_COMPRESSED: i64 = 67108864;

// Returns true when `src` starts with the 8-byte PNG signature.
fn anim_png_probe(src: const u8[:]) -> bool {
    guard src.len >= 8 else { return false; }
    return src[0] == 0x89 && src[1] == 0x50 && src[2] == 0x4E && src[3] == 0x47
        && src[4] == 0x0D && src[5] == 0x0A && src[6] == 0x1A && src[7] == 0x0A;
}

fn apng_read_chunk(src: const u8[:], pos: i64) -> u32, i64, i64, i64, bool {
    guard pos >= 0 && pos + 12 <= src.len else { return 0, 0, 0, pos, false; }
    let clen_u, ok_len = anim_read_u32_be(src, pos);
    let tag, ok_tag = anim_read_u32_be(src, pos + 4);
    guard ok_len && ok_tag else { return 0, 0, 0, pos, false; }
    let clen: i64 = clen_u;
    let pay_off = pos + 8;
    guard clen <= 0x7FFFFFFF && pay_off + clen + 4 <= src.len else { return 0, 0, 0, pos, false; }
    return tag, pay_off, clen, pay_off + clen + 4, true;
}

fn apng_valid_fmt(ct: i32, bd: i32) -> bool {
    guard bd >= 1 && bd <= 16 && (bd & (bd - 1)) == 0 else { return false; }
    if ct == 0 { return true; }
    if ct == 3 { return bd <= 8; }
    return (ct == 2 || ct == 4 || ct == 6) && bd >= 8;
}

fn apng_set_ihdr_fmt(dec: AnimImageDecoder&, bd: i32, ct: i32, comp: u8, filt: u8, ilace: i32) -> bool {
    guard comp == 0 && filt == 0 && (ilace == 0 || ilace == 1) else { return false; }
    guard apng_valid_fmt(ct, bd) else { return false; }
    dec.png.bit_depth = bd;
    dec.png.color_type = ct;
    dec.png.interlace = ilace;
    return true;
}

fn apng_parse_ihdr(dec: AnimImageDecoder&, src: const u8[:]) -> i64, i64, DemuxStatus {
    let tag, pay_off, clen, _, ok = apng_read_chunk(src, 8);
    guard ok && tag == PNG_TAG_IHDR && clen == 13 else { return 0, 0, DemuxStatus.InvalidHeader; }
    guard pay_off >= 0 && pay_off + 13 <= src.len else { return 0, 0, DemuxStatus.InvalidHeader; }
    let w_u, ok_w = anim_read_u32_be(src, pay_off);
    let h_u, ok_h = anim_read_u32_be(src, pay_off + 4);
    guard ok_w && ok_h else { return 0, 0, DemuxStatus.InvalidHeader; }
    let bd:    i32 = src[pay_off + 8];
    let ct:    i32 = src[pay_off + 9];
    let ilace: i32 = src[pay_off + 12];
    guard apng_set_ihdr_fmt(dec, bd, ct, src[pay_off + 10], src[pay_off + 11], ilace) else {
        return 0, 0, DemuxStatus.InvalidHeader;
    }
    let w: i64 = w_u;
    let h: i64 = h_u;
    return w, h, DemuxStatus.Ok;
}

fn apng_parse_trns_rgb(dec: AnimImageDecoder&, src: const u8[:], pay_off: i64, clen: i64) -> DemuxStatus {
    guard clen == 6 else { return DemuxStatus.InvalidHeader; }
    let rv, ok_r = anim_read_u16_be(src, pay_off);
    let gv, ok_g = anim_read_u16_be(src, pay_off + 2);
    let bv, ok_b = anim_read_u16_be(src, pay_off + 4);
    guard ok_r && ok_g && ok_b else { return DemuxStatus.InvalidHeader; }
    dec.png.trns_r = rv as! u16;
    dec.png.trns_g = gv as! u16;
    dec.png.trns_b = bv as! u16;
    dec.png.trns_rgb_valid = true;
    return DemuxStatus.Ok;
}

fn apng_parse_trns(dec: AnimImageDecoder&, src: const u8[:], pay_off: i64, clen: i64) -> DemuxStatus {
    guard pay_off >= 0 && pay_off + clen <= src.len else { return DemuxStatus.InvalidHeader; }
    let ct = dec.png.color_type;
    if ct == 3 {
        guard clen > 0 && clen <= 256 else { return DemuxStatus.InvalidHeader; }
        let slice = src[pay_off..pay_off + clen];
        for i in clen { dec.png.trns[i] = slice[i]; }
        dec.png.trns_cnt = clen as! i32;
        return DemuxStatus.Ok;
    }
    if ct == 0 {
        guard clen == 2 else { return DemuxStatus.InvalidHeader; }
        let rv, ok = anim_read_u16_be(src, pay_off);
        guard ok else { return DemuxStatus.InvalidHeader; }
        dec.png.trns_r = rv as! u16;
        dec.png.trns_rgb_valid = true;
        return DemuxStatus.Ok;
    }
    if ct == 2 { return apng_parse_trns_rgb(dec, src, pay_off, clen); }
    return DemuxStatus.InvalidHeader;
}

fn apng_parse_plte(dec: AnimImageDecoder&, src: const u8[:], pay_off: i64, clen: i64) -> DemuxStatus {
    guard clen > 0 && clen <= 768 && (clen % 3) == 0 && pay_off >= 0 && pay_off + clen <= src.len else {
        return DemuxStatus.InvalidHeader;
    }
    let slice = src[pay_off..pay_off + clen];
    for i in clen { dec.png.plte[i] = slice[i]; }
    dec.png.plte_cnt = (clen / 3) as! i32;
    return DemuxStatus.Ok;
}

fn apng_parse_actl(dec: AnimImageDecoder&, src: const u8[:], pay_off: i64, clen: i64) -> DemuxStatus {
    guard clen == 8 && !dec.png.saw_actl else { return DemuxStatus.InvalidHeader; }
    let nf_u, ok_nf = anim_read_u32_be(src, pay_off);
    let np_u, ok_np = anim_read_u32_be(src, pay_off + 4);
    guard ok_nf && ok_np && nf_u > 0 && nf_u <= 0x7FFFFFFF && np_u <= 0x7FFFFFFF else {
        return DemuxStatus.InvalidHeader;
    }
    dec.png.saw_actl = true;
    dec.png.num_frames = nf_u as! i32;
    dec.png.num_plays = np_u as! i32;
    return DemuxStatus.Ok;
}

fn apng_parse_hdr_chunk(dec: AnimImageDecoder&, src: const u8[:], tag: u32, pay_off: i64, clen: i64) -> DemuxStatus {
    if tag == PNG_TAG_PLTE { return apng_parse_plte(dec, src, pay_off, clen); }
    if tag == PNG_TAG_TRNS { return apng_parse_trns(dec, src, pay_off, clen); }
    if tag == PNG_TAG_ACTL { return apng_parse_actl(dec, src, pay_off, clen); }
    return DemuxStatus.Ok;
}

fn apng_scan_init_chunks(dec: AnimImageDecoder&, src: const u8[:]) -> DemuxStatus {
    var p: i64 = 33;
    let src_end = src.len;
    while p + 12 <= src_end {
        let tag, pay_off, clen, next_pos, ok = apng_read_chunk(src, p);
        guard ok else { return DemuxStatus.InvalidHeader; }
        if tag == PNG_TAG_IDAT || tag == PNG_TAG_FCTL {
            guard dec.png.color_type != 3 || dec.png.plte_cnt > 0 else { return DemuxStatus.InvalidHeader; }
            dec.data_start = p;
            return DemuxStatus.Ok;
        }
        if tag == PNG_TAG_IEND { return DemuxStatus.InvalidHeader; }
        let hst = apng_parse_hdr_chunk(dec, src, tag, pay_off, clen);
        guard hst == DemuxStatus.Ok else { return hst; }
        p = next_pos;
    }
    return DemuxStatus.InvalidHeader;
}

fn apng_fctl_delay_us(src: const u8[:], pay_off: i64, clen: i64) -> i64 {
    guard clen >= 26 && pay_off >= 0 && pay_off + 24 <= src.len else { return 0; }
    let num_u, ok_n = anim_read_u16_be(src, pay_off + 20);
    let den_u, ok_d = anim_read_u16_be(src, pay_off + 22);
    guard ok_n && ok_d else { return 0; }
    let den: i64 = if den_u == 0 { 100 } else { den_u };
    let num: i64 = num_u;
    return (num * 1000000) / den;
}

fn apng_scan_duration_us(src: const u8[:], start_pos: i64) -> i64 {
    var total: i64 = 0;
    var p = start_pos;
    let src_end = src.len;
    while p + 12 <= src_end {
        let tag, pay_off, clen, next_pos, ok = apng_read_chunk(src, p);
        if !ok { break; }
        if tag == PNG_TAG_FCTL { total += apng_fctl_delay_us(src, pay_off, clen); }
        if tag == PNG_TAG_IEND { break; }
        p = next_pos;
    }
    return total;
}

fn apng_build_info(dec: const AnimImageDecoder&, src: const u8[:], w: i64, h: i64) -> AnimImageInfo {
    let has_a = dec.png.color_type == 4 || dec.png.color_type == 6
        || dec.png.trns_cnt > 0 || dec.png.trns_rgb_valid;
    let fcnt = if dec.png.saw_actl { dec.png.num_frames } else { 1 };
    let dur_us = if dec.png.saw_actl && fcnt > 1 { apng_scan_duration_us(src, dec.data_start) } else { 0 };
    return AnimImageInfo {
        format:      AnimImageFormat.Apng,
        width:       w,
        height:      h,
        loop_count:  if dec.png.saw_actl { dec.png.num_plays } else { 1 },
        frame_count: fcnt,
        duration_us: dur_us,
        has_alpha:   has_a,
    };
}

// Parses PNG/APNG headers without allocating `AnimCanvas` buffers.
fn anim_apng_init_meta(dec: AnimImageDecoder&, src: const u8[:]) -> AnimImageInfo, DemuxStatus {
    dec = AnimImageDecoder {};
    guard anim_png_probe(src) else { return dec.info, DemuxStatus.InvalidHeader; }
    let w, h, st = apng_parse_ihdr(dec, src);
    guard st == DemuxStatus.Ok else { return dec.info, st; }
    guard anim_valid_dims(w, h) else { return dec.info, DemuxStatus.InvalidHeader; }
    let sst = apng_scan_init_chunks(dec, src);
    guard sst == DemuxStatus.Ok else { return dec.info, sst; }
    dec.format = AnimImageFormat.Apng;
    dec.pos = dec.data_start;
    dec.info = apng_build_info(dec, src, w, h);
    return dec.info, DemuxStatus.Ok;
}

// Parses PNG/APNG headers and initializes `dec` and `canvas` for frame decoding.
fn anim_apng_init(dec: AnimImageDecoder&, src: const u8[:], canvas: AnimCanvas&) -> AnimImageInfo, DemuxStatus {
    let info, st = anim_apng_init_meta(dec, src);
    guard st == DemuxStatus.Ok else { return dec.info, st; }
    let cst = anim_init_canvas(canvas, info.width, info.height, 0);
    guard cst == DemuxStatus.Ok else { return dec.info, cst; }
    return info, DemuxStatus.Ok;
}

// Resets APNG decode state and canvas buffers back to frame 0.
fn anim_apng_reset(dec: AnimImageDecoder&, canvas: AnimCanvas&) {
    dec.pos = dec.data_start;
    dec.frame_idx = 0;
    dec.pts_us = 0;
    dec.ended = false;
    dec.prev_dispose = AnimDisposeMode.None;
    dec.prev_clear_rgba = 0;
    dec.prev_x = 0;
    dec.prev_y = 0;
    dec.prev_w = 0;
    dec.prev_h = 0;
    dec.png.idat_consumed = false;
    dec.png.fctl_ready = false;
    dec.png.fx = 0;
    dec.png.fy = 0;
    dec.png.fw = 0;
    dec.png.fh = 0;
    dec.png.delay_num = 0;
    dec.png.delay_den = 0;
    dec.png.dispose_op = 0;
    dec.png.blend_op = 0;
    if canvas.rgba.len > 0 { fill(canvas.rgba[..], 0); }
    if canvas.prev_rgba.len > 0 { fill(canvas.prev_rgba[..], 0); }
}

fn apng_channels(ct: i32) -> i64 {
    if ct == 2 { return 3; }
    if ct == 4 { return 2; }
    if ct == 6 { return 4; }
    return 1;
}

fn apng_raw_bytes(fw: i64, fh: i64, ct: i32, bd: i32, ilace: i32) -> i64 {
    guard fw > 0 && fh > 0 else { return 0; }
    let bd64: i64 = bd;
    let bpp_bits = apng_channels(ct) * bd64;
    if ilace == 0 { return fh * (1 + (fw * bpp_bits + 7) / 8); }
    let x0: i64[7] = [0, 4, 0, 2, 0, 1, 0];
    let dx: i64[7] = [8, 8, 4, 4, 2, 2, 1];
    let y0: i64[7] = [0, 0, 4, 0, 2, 0, 1];
    let dy: i64[7] = [8, 8, 8, 4, 4, 2, 2];
    var total: i64 = 0;
    for pass_idx in 7 {
        if fw > x0[pass_idx] && fh > y0[pass_idx] {
            let pw = (fw - x0[pass_idx] + dx[pass_idx] - 1) / dx[pass_idx];
            let ph = (fh - y0[pass_idx] + dy[pass_idx] - 1) / dy[pass_idx];
            total += ph * (1 + (pw * bpp_bits + 7) / 8);
        }
    }
    return total;
}

fn apng_read_u32_pair(src: const u8[:], off: i64) -> i64, i64, bool {
    let a, ok_a = anim_read_u32_be(src, off);
    let b, ok_b = anim_read_u32_be(src, off + 4);
    guard ok_a && ok_b else { return 0, 0, false; }
    let ai: i64 = a;
    let bi: i64 = b;
    return ai, bi, true;
}

fn apng_fctl_valid(dec: const AnimImageDecoder&, fx: i64, fy: i64, fw: i64, fh: i64, disp: i32, blend: i32) -> bool {
    guard fw > 0 && fh > 0 && disp <= 2 && blend <= 1 else { return false; }
    return fx + fw <= dec.info.width && fy + fh <= dec.info.height;
}

fn apng_parse_fctl(dec: AnimImageDecoder&, src: const u8[:], pay_off: i64, clen: i64) -> DemuxStatus {
    guard clen == 26 && pay_off >= 0 && pay_off + 26 <= src.len else { return DemuxStatus.Corrupted; }
    let fw, fh, ok_wh = apng_read_u32_pair(src, pay_off + 4);
    let fx, fy, ok_xy = apng_read_u32_pair(src, pay_off + 12);
    let dn_u, ok_n = anim_read_u16_be(src, pay_off + 20);
    let dd_u, ok_d = anim_read_u16_be(src, pay_off + 22);
    guard ok_wh && ok_xy && ok_n && ok_d else { return DemuxStatus.Corrupted; }
    let disp:  i32 = src[pay_off + 24];
    let blend: i32 = src[pay_off + 25];
    guard apng_fctl_valid(dec, fx, fy, fw, fh, disp, blend) else { return DemuxStatus.Corrupted; }
    dec.png.fx = fx;
    dec.png.fy = fy;
    dec.png.fw = fw;
    dec.png.fh = fh;
    dec.png.delay_num = dn_u as! i32;
    dec.png.delay_den = dd_u as! i32;
    dec.png.dispose_op = disp;
    dec.png.blend_op = blend;
    dec.png.fctl_ready = true;
    return DemuxStatus.Ok;
}

fn apng_append_data(dst: u8[>..]&, src: const u8[:], off: i64, len: i64) -> DemuxStatus {
    if len == 0 { return DemuxStatus.Ok; }
    guard len > 0 && off >= 0 && off + len <= src.len else { return DemuxStatus.Corrupted; }
    guard dst.len + len <= APNG_MAX_COMPRESSED else { return DemuxStatus.Corrupted; }
    dst.append(src[off..off + len]);
    return DemuxStatus.Ok;
}

fn apng_collect_static(dec: AnimImageDecoder&, src: const u8[:], buf: u8[>..]&) -> DemuxStatus {
    var p = dec.pos;
    let src_end = src.len;
    while p + 12 <= src_end {
        let tag, pay_off, clen, next_pos, ok = apng_read_chunk(src, p);
        guard ok else { return DemuxStatus.Corrupted; }
        if tag == PNG_TAG_IDAT {
            let ast = apng_append_data(buf, src, pay_off, clen);
            guard ast == DemuxStatus.Ok else { return ast; }
        } else if tag == PNG_TAG_IEND {
            dec.pos = next_pos;
            dec.ended = true;
            return if buf.len > 0 { DemuxStatus.Ok } else { DemuxStatus.Corrupted };
        }
        p = next_pos;
    }
    return DemuxStatus.Corrupted;
}

fn apng_handle_data_chunk(
    dec:       AnimImageDecoder&,
    src:       const u8[:],
    tag:       u32,
    pay_off:   i64,
    clen:      i64,
    buf:       u8[>..]&,
    used_idat: bool&,
) -> DemuxStatus {
    if tag == PNG_TAG_IDAT {
        if !dec.png.fctl_ready {
            dec.png.idat_consumed = true;
            return DemuxStatus.Ok;
        }
        guard !dec.png.idat_consumed else { return DemuxStatus.Corrupted; }
        used_idat = true;
        return apng_append_data(buf, src, pay_off, clen);
    }
    guard dec.png.fctl_ready && !used_idat && clen >= 4 else { return DemuxStatus.Corrupted; }
    dec.png.idat_consumed = true;
    return apng_append_data(buf, src, pay_off + 4, clen - 4);
}

fn apng_finish_frame_at_fctl(dec: AnimImageDecoder&, p: i64, used_idat: bool, buf_len: i64) -> DemuxStatus {
    dec.pos = p;
    if used_idat { dec.png.idat_consumed = true; }
    return if buf_len > 0 { DemuxStatus.Ok } else { DemuxStatus.Corrupted };
}

fn apng_finish_at_iend(dec: AnimImageDecoder&, next_pos: i64, used_idat: bool, buf_len: i64) -> DemuxStatus {
    dec.pos = next_pos;
    dec.ended = true;
    if used_idat { dec.png.idat_consumed = true; }
    if dec.png.fctl_ready && buf_len > 0 { return DemuxStatus.Ok; }
    return if dec.frame_idx == 0 { DemuxStatus.Corrupted } else { DemuxStatus.End };
}

fn apng_collect_actl(dec: AnimImageDecoder&, src: const u8[:], buf: u8[>..]&) -> DemuxStatus {
    var p = dec.pos;
    let src_end = src.len;
    var used_idat = false;
    while p + 12 <= src_end {
        let tag, pay_off, clen, next_pos, ok = apng_read_chunk(src, p);
        guard ok else { return DemuxStatus.Corrupted; }
        if tag == PNG_TAG_FCTL {
            if dec.png.fctl_ready { return apng_finish_frame_at_fctl(dec, p, used_idat, buf.len); }
            let fst = apng_parse_fctl(dec, src, pay_off, clen);
            guard fst == DemuxStatus.Ok else { return fst; }
        } else if tag == PNG_TAG_IEND {
            return apng_finish_at_iend(dec, next_pos, used_idat, buf.len);
        } else if tag == PNG_TAG_IDAT || tag == PNG_TAG_FDAT {
            let dst = apng_handle_data_chunk(dec, src, tag, pay_off, clen, buf, used_idat);
            guard dst == DemuxStatus.Ok else { return dst; }
        }
        p = next_pos;
    }
    return DemuxStatus.Corrupted;
}

fn apng_rect_fits(cw: i64, ch: i64, fx: i64, fy: i64, fw: i64, fh: i64) -> bool {
    guard cw > 0 && ch > 0 && fw > 0 && fh > 0 else { return false; }
    return fx >= 0 && fy >= 0 && fx + fw <= cw && fy + fh <= ch;
}

fn apng_blend_row(drow: u8[:], srow: const u8[:], fw: i64) {
    for col in fw {
        let p = col * 4;
        guard p >= 0 && p + 4 <= srow.len && p + 4 <= drow.len else { return; }
        anim_blend_rgba_px(drow, p, srow[p], srow[p + 1], srow[p + 2], srow[p + 3]);
    }
}

fn apng_composite_rect(canvas: AnimCanvas&, fx: i64, fy: i64, fw: i64, fh: i64, blend_op: i32) {
    let cw = canvas.width;
    let ch = canvas.height;
    let span = fw * 4;
    guard apng_rect_fits(cw, ch, fx, fy, fw, fh) && span > 0 else { return; }
    let rgba_len = canvas.rgba.len;
    let src_len = canvas.scratch.len;
    for row in fh {
        let src_off = row * span;
        let dst_off = ((fy + row) * cw + fx) * 4;
        guard src_off >= 0 && src_off + span <= src_len && dst_off >= 0 && dst_off + span <= rgba_len else { return; }
        if blend_op == 0 {
            canvas.rgba[dst_off..dst_off + span].move_from(canvas.scratch[src_off..src_off + span]);
        } else {
            apng_blend_row(canvas.rgba[dst_off..dst_off + span], canvas.scratch[src_off..src_off + span], fw);
        }
    }
}

fn apng_commit_frame(dec: AnimImageDecoder&, canvas: AnimCanvas&, meta: AnimFrameMeta&) {
    let fx = dec.png.fx;
    let fy = dec.png.fy;
    let fw = dec.png.fw;
    let fh = dec.png.fh;
    let disp = dec.png.dispose_op;
    let blend = dec.png.blend_op;
    anim_apply_prev_dispose(dec, canvas);
    if disp == 2 { anim_save_prev_rect(canvas, fx, fy, fw, fh); }
    apng_composite_rect(canvas, fx, fy, fw, fh, blend);
    dec.prev_x = fx;
    dec.prev_y = fy;
    dec.prev_w = fw;
    dec.prev_h = fh;
    dec.prev_clear_rgba = 0;
    if disp == 1 {
        dec.prev_dispose = AnimDisposeMode.Background;
    } else if disp == 2 {
        dec.prev_dispose = AnimDisposeMode.Previous;
    } else {
        dec.prev_dispose = AnimDisposeMode.None;
    }
    var delay_us: i64 = 0;
    if dec.png.saw_actl {
        let den: i64 = if dec.png.delay_den == 0 { 100 } else { dec.png.delay_den };
        let num: i64 = dec.png.delay_num;
        delay_us = (num * 1000000) / den;
    }
    meta = AnimFrameMeta {
        width:       dec.info.width,
        height:      dec.info.height,
        delay_us:    delay_us,
        pts_us:      dec.pts_us,
        frame_index: dec.frame_idx,
    };
    dec.pts_us += delay_us;
    dec.frame_idx += 1;
    if !dec.png.saw_actl || dec.frame_idx >= dec.png.num_frames { dec.ended = true; }
    dec.png.fctl_ready = false;
}

// Decodes the next PNG/APNG frame and composites it onto `canvas.rgba`.
fn anim_apng_next_frame(dec: AnimImageDecoder&, src: const u8[:], canvas: AnimCanvas&, meta: AnimFrameMeta&) -> DemuxStatus {
    if dec.ended { return DemuxStatus.End; }
    canvas.idat_buf.clear();
    let cst = if dec.png.saw_actl {
        apng_collect_actl(dec, src, canvas.idat_buf)
    } else {
        apng_collect_static(dec, src, canvas.idat_buf)
    };
    guard cst == DemuxStatus.Ok else { return cst; }
    if !dec.png.saw_actl {
        dec.png.fx = 0;
        dec.png.fy = 0;
        dec.png.fw = dec.info.width;
        dec.png.fh = dec.info.height;
        dec.png.dispose_op = 0;
        dec.png.blend_op = 0;
    }
    let raw_need = apng_raw_bytes(dec.png.fw, dec.png.fh, dec.png.color_type, dec.png.bit_depth, dec.png.interlace);
    guard raw_need > 0 else { return DemuxStatus.Corrupted; }
    canvas.decode_buf.clear();
    let zerr = kometa_video::inflate_zlib(canvas.idat_buf[..], canvas.decode_buf, raw_need);
    guard kometa_video::ok(zerr) else { return DemuxStatus.Corrupted; }
    let pst = anim_png_decode_rgba_rows(canvas.decode_buf[..], dec.png.fw, dec.png.fh, dec.png, canvas.scratch);
    guard pst == DemuxStatus.Ok else { return pst; }
    apng_commit_frame(dec, canvas, meta);
    return DemuxStatus.Ok;
}
