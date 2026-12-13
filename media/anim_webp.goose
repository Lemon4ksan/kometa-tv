// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// WebP (`RIFF WEBP`) static and animated (`VP8X`/`ANIM`/`ANMF`/`ALPH`/`VP8 `/`VP8L`) decoder.
namespace kometa_tv;

const WEBP_TAG_RIFF: u32 = 0x52494646;
const WEBP_TAG_WEBP: u32 = 0x57454250;
const WEBP_TAG_VP8X: u32 = 0x56503858;
const WEBP_TAG_ANIM: u32 = 0x414E494D;
const WEBP_TAG_ANMF: u32 = 0x414E4D46;
const WEBP_TAG_ALPH: u32 = 0x414C5048;
const WEBP_TAG_VP8:  u32 = 0x56503820;
const WEBP_TAG_VP8L: u32 = 0x5650384C;

fn webp_riff_limit(src: const u8[:]) -> i64, bool {
    guard src.len >= 12 else { return 0, false; }
    let riff, ok_r = anim_read_u32_be(src, 0);
    let riff_sz, ok_s = anim_read_u32_le(src, 4);
    let webp, ok_w = anim_read_u32_be(src, 8);
    let riff_sz64: i64 = riff_sz;
    guard ok_r && ok_s && ok_w && riff == WEBP_TAG_RIFF && webp == WEBP_TAG_WEBP && riff_sz64 >= 4 else {
        return 0, false;
    }
    let riff_end = 8 + riff_sz64;
    return if riff_end < src.len { riff_end } else { src.len }, true;
}

fn webp_read_chunk(src: const u8[:], off: i64, limit: i64) -> u32, i64, i64, i64, bool {
    guard off >= 0 && off + 8 <= limit && limit <= src.len else { return 0, 0, 0, 0, false; }
    let tag, ok_t = anim_read_u32_be(src, off);
    let sz32, ok_s = anim_read_u32_le(src, off + 4);
    guard ok_t && ok_s else { return 0, 0, 0, 0, false; }
    let pay_sz: i64 = sz32;
    let pay_off = off + 8;
    let pay_end = pay_off + pay_sz;
    guard pay_end >= pay_off && pay_end <= limit else { return 0, 0, 0, 0, false; }
    let odd_pad = pay_sz & 1;
    let next_off = if pay_end + odd_pad <= limit { pay_end + odd_pad } else { pay_end };
    return tag, pay_off, pay_sz, next_off, true;
}

fn webp_vp8l_has_alpha(src: const u8[:], off: i64, sz: i64) -> bool {
    guard sz >= 5 && off >= 0 && off + 5 <= src.len else { return false; }
    return (src[off + 4] & 0x10) != 0;
}

fn webp_parse_vp8_dims(src: const u8[:], off: i64, sz: i64) -> i64, i64, bool {
    guard sz >= 10 && off >= 0 && off + sz <= src.len else { return 0, 0, false; }
    guard (src[off] & 1) == 0 else { return 0, 0, false; }
    guard src[off + 3] == 0x9D && src[off + 4] == 0x01 && src[off + 5] == 0x2A else { return 0, 0, false; }
    let rw, ok_w = anim_read_u16_le(src, off + 6);
    let rh, ok_h = anim_read_u16_le(src, off + 8);
    guard ok_w && ok_h else { return 0, 0, false; }
    let w: i64 = rw & 0x3FFF;
    let h: i64 = rh & 0x3FFF;
    return w, h, w > 0 && h > 0;
}

fn webp_scan_anim_chunk(dec: AnimImageDecoder&, src: const u8[:], c_off: i64, c_sz: i64) -> DemuxStatus {
    guard c_sz >= 6 && c_off >= 0 && c_off + 6 <= src.len else { return DemuxStatus.InvalidHeader; }
    dec.webp.bg_rgba = anim_pack_rgba(src[c_off + 2], src[c_off + 1], src[c_off], src[c_off + 3]);
    let lc, ok_lc = anim_read_u16_le(src, c_off + 4);
    guard ok_lc else { return DemuxStatus.InvalidHeader; }
    dec.info.loop_count = lc as! i32;
    return DemuxStatus.Ok;
}

fn webp_scan_vp8x_static_chunk(dec: AnimImageDecoder&, src: const u8[:], tag: u32, c_off: i64, c_sz: i64) {
    if tag == WEBP_TAG_ALPH && dec.webp.static_alph_len == 0 {
        dec.webp.static_alph_off = c_off;
        dec.webp.static_alph_len = c_sz;
        dec.webp.has_alpha = true;
        return;
    }
    guard dec.webp.static_len == 0 && (tag == WEBP_TAG_VP8 || tag == WEBP_TAG_VP8L) else { return; }
    dec.webp.static_off = c_off;
    dec.webp.static_len = c_sz;
    dec.webp.static_is_vp8l = tag == WEBP_TAG_VP8L;
    if dec.webp.static_is_vp8l && webp_vp8l_has_alpha(src, c_off, c_sz) {
        dec.webp.has_alpha = true;
    }
}

fn webp_scan_vp8x_chunk(
    dec:   AnimImageDecoder&,
    src:   const u8[:],
    off:   i64,
    tag:   u32,
    c_off: i64,
    c_sz:  i64,
) -> DemuxStatus {
    if tag == WEBP_TAG_ANIM { return webp_scan_anim_chunk(dec, src, c_off, c_sz); }
    if tag == WEBP_TAG_ANMF {
        guard dec.webp.has_anim else { return DemuxStatus.Ok; }
        if dec.webp.first_chunk_off == 0 { dec.webp.first_chunk_off = off; }
        dec.info.frame_count += 1;
        if c_sz >= 16 && c_off >= 0 && c_off + 16 <= src.len {
            let dur, ok_d = anim_read_u24_le(src, c_off + 12);
            if ok_d { dec.info.duration_us += (dur as! i64) * 1000; }
        }
        return DemuxStatus.Ok;
    }
    if !dec.webp.has_anim {
        webp_scan_vp8x_static_chunk(dec, src, tag, c_off, c_sz);
    }
    return DemuxStatus.Ok;
}

fn webp_finalize_vp8x(dec: AnimImageDecoder&) -> DemuxStatus {
    if dec.webp.has_anim {
        guard dec.info.frame_count > 0 && dec.webp.first_chunk_off > 0 else {
            return DemuxStatus.InvalidHeader;
        }
        if dec.info.frame_count <= 1 { dec.info.duration_us = 0; }
        dec.data_start = dec.webp.first_chunk_off;
        return DemuxStatus.Ok;
    }
    guard dec.webp.static_len > 0 else { return DemuxStatus.InvalidHeader; }
    dec.info.frame_count = 1;
    dec.data_start = 12;
    return DemuxStatus.Ok;
}

fn webp_scan_vp8x_chunks(dec: AnimImageDecoder&, src: const u8[:], start_off: i64, limit: i64) -> DemuxStatus {
    var off = start_off;
    while off < limit {
        let tag, c_off, c_sz, c_next, ok_c = webp_read_chunk(src, off, limit);
        guard ok_c else { return DemuxStatus.InvalidHeader; }
        let st = webp_scan_vp8x_chunk(dec, src, off, tag, c_off, c_sz);
        if !st.ok() { return st; }
        off = c_next;
    }
    return webp_finalize_vp8x(dec);
}

fn webp_parse_vp8x(
    dec:      AnimImageDecoder&,
    src:      const u8[:],
    pay_off:  i64,
    pay_sz:   i64,
    next_off: i64,
    limit:    i64,
) -> i64, i64, DemuxStatus {
    guard pay_sz >= 10 && pay_off >= 0 && pay_off + 10 <= src.len else {
        return 0, 0, DemuxStatus.InvalidHeader;
    }
    let flags = src[pay_off];
    let cw, ok_w = anim_read_u24_le(src, pay_off + 4);
    let ch, ok_h = anim_read_u24_le(src, pay_off + 7);
    guard ok_w && ok_h else { return 0, 0, DemuxStatus.InvalidHeader; }
    let w: i64 = cw + 1;
    let h: i64 = ch + 1;
    dec.webp.has_vp8x = true;
    dec.webp.has_anim = (flags & 0x02) != 0;
    dec.webp.has_alpha = (flags & 0x10) != 0;
    dec.info.loop_count = if dec.webp.has_anim { 0 } else { 1 };
    let st = webp_scan_vp8x_chunks(dec, src, next_off, limit);
    if !st.ok() { return 0, 0, st; }
    return w, h, DemuxStatus.Ok;
}

// Returns true when `src` begins with a `RIFF....WEBP` header.
fn anim_webp_probe(src: const u8[:]) -> bool {
    guard src.len >= 12 else { return false; }
    let riff, ok_r = anim_read_u32_be(src, 0);
    let webp, ok_w = anim_read_u32_be(src, 8);
    return ok_r && ok_w && riff == WEBP_TAG_RIFF && webp == WEBP_TAG_WEBP;
}

// Parses WebP container headers without allocating `AnimCanvas` buffers.
fn anim_webp_init_meta(dec: AnimImageDecoder&, src: const u8[:]) -> AnimImageInfo, DemuxStatus {
    dec.format = AnimImageFormat.Webp;
    dec.info = AnimImageInfo { format: AnimImageFormat.Webp };
    dec.pos = 0;
    dec.data_start = 0;
    dec.frame_idx = 0;
    dec.pts_us = 0;
    dec.ended = false;
    dec.prev_dispose = AnimDisposeMode.None;
    dec.prev_clear_rgba = 0;
    dec.prev_x = 0;
    dec.prev_y = 0;
    dec.prev_w = 0;
    dec.prev_h = 0;
    dec.webp = AnimWebpMeta {};
    let limit, ok_lim = webp_riff_limit(src);
    guard ok_lim else { return dec.info, DemuxStatus.InvalidHeader; }
    let tag, pay_off, pay_sz, next_off, ok_c = webp_read_chunk(src, 12, limit);
    guard ok_c else { return dec.info, DemuxStatus.InvalidHeader; }
    var w: i64 = 0;
    var h: i64 = 0;
    if tag == WEBP_TAG_VP8X {
        let vw, vh, st = webp_parse_vp8x(dec, src, pay_off, pay_sz, next_off, limit);
        if !st.ok() { return dec.info, st; }
        w = vw;
        h = vh;
    } else if tag == WEBP_TAG_VP8 {
        let vw, vh, ok_v = webp_parse_vp8_dims(src, pay_off, pay_sz);
        guard ok_v else { return dec.info, DemuxStatus.InvalidHeader; }
        w = vw;
        h = vh;
        dec.info.frame_count = 1;
        dec.info.loop_count = 1;
        dec.data_start = 12;
        dec.webp.static_off = pay_off;
        dec.webp.static_len = pay_sz;
    } else if tag == WEBP_TAG_VP8L {
        guard pay_off >= 0 && pay_off + pay_sz <= src.len else { return dec.info, DemuxStatus.InvalidHeader; }
        let vw, vh, herr = kometa_video::vp8l_parse_header(src[pay_off..(pay_off + pay_sz)]);
        guard kometa_video::ok(herr) else { return dec.info, DemuxStatus.InvalidHeader; }
        w = vw;
        h = vh;
        dec.info.frame_count = 1;
        dec.info.loop_count = 1;
        dec.data_start = 12;
        dec.webp.static_off = pay_off;
        dec.webp.static_len = pay_sz;
        dec.webp.static_is_vp8l = true;
        dec.webp.has_alpha = webp_vp8l_has_alpha(src, pay_off, pay_sz);
    } else {
        return dec.info, DemuxStatus.InvalidHeader;
    }
    guard anim_valid_dims(w, h) else { return dec.info, DemuxStatus.InvalidHeader; }
    dec.info.width = w;
    dec.info.height = h;
    dec.info.has_alpha = dec.webp.has_alpha;
    dec.pos = dec.data_start;
    return dec.info, DemuxStatus.Ok;
}

// Parses WebP container headers (`VP8X`, `ANIM`, `ANMF`, or static `VP8 `/`VP8L`) and initializes `canvas`.
fn anim_webp_init(dec: AnimImageDecoder&, src: const u8[:], canvas: AnimCanvas&) -> AnimImageInfo, DemuxStatus {
    let info, st = anim_webp_init_meta(dec, src);
    if !st.ok() { return dec.info, st; }
    let cst = anim_init_canvas(canvas, info.width, info.height, dec.webp.bg_rgba);
    if !cst.ok() { return dec.info, cst; }
    return info, DemuxStatus.Ok;
}

fn webp_apply_alph(
    src:      const u8[:],
    alph_off: i64,
    alph_len: i64,
    fw:       i64,
    fh:       i64,
    canvas:   AnimCanvas&,
) -> DemuxStatus {
    guard alph_len > 0 && alph_off >= 0 && alph_off + alph_len <= src.len else { return DemuxStatus.Corrupted; }
    let a_err = kometa_video::webp_decode_alph_chunk(src[alph_off..(alph_off + alph_len)], fw, fh, canvas.decode_buf);
    let n_px = fw * fh;
    guard kometa_video::ok(a_err) && canvas.decode_buf.len == n_px else { return DemuxStatus.Corrupted; }
    let sc = canvas.scratch[..];
    let ab = canvas.decode_buf[..];
    guard sc.len >= n_px * 4 && ab.len >= n_px else { return DemuxStatus.Corrupted; }
    let sc_fit = sc[0..(n_px * 4)];
    let ab_fit = ab[0..n_px];
    for i in n_px {
        sc_fit[i * 4 + 3] = ab_fit[i];
    }
    return DemuxStatus.Ok;
}

fn webp_decode_frame_pixels(
    src:      const u8[:],
    img_off:  i64,
    img_len:  i64,
    is_vp8l:  bool,
    alph_off: i64,
    alph_len: i64,
    fw:       i64,
    fh:       i64,
    canvas:   AnimCanvas&,
    vp8:      kometa_video::Vp8Decoder&,
    yuv_tmp:  kometa_video::VideoFrame&,
) -> DemuxStatus {
    guard img_len > 0 && img_off >= 0 && img_off + img_len <= src.len else { return DemuxStatus.Corrupted; }
    let chunk = src[img_off..(img_off + img_len)];
    if is_vp8l {
        guard alph_len == 0 else { return DemuxStatus.Corrupted; }
        var dw: i64 = 0;
        var dh: i64 = 0;
        let err = kometa_video::vp8l_decode_rgba(chunk, canvas.scratch, dw, dh);
        guard kometa_video::ok(err) && dw == fw && dh == fh else { return DemuxStatus.Corrupted; }
        return DemuxStatus.Ok;
    }
    guard chunk.len >= 10 && (chunk[0] & 1) == 0 else { return DemuxStatus.Corrupted; }
    if vp8.mb_cols == 0 { kometa_video::vp8_init(vp8); }
    let err = kometa_video::vp8_decode_frame(vp8, chunk, yuv_tmp);
    guard kometa_video::ok(err) && vp8.last_shown && yuv_tmp.width == fw && yuv_tmp.height == fh else {
        return DemuxStatus.Corrupted;
    }
    anim_ensure_u8_len(canvas.scratch, fw * fh * 4, 0);
    let cerr = kometa_video::to_rgba8(yuv_tmp, canvas.scratch[..], fw * 4, kometa_video::RgbaOrder.Rgba);
    guard kometa_video::ok(cerr) else { return DemuxStatus.Corrupted; }
    if alph_len > 0 { return webp_apply_alph(src, alph_off, alph_len, fw, fh, canvas); }
    return DemuxStatus.Ok;
}

fn webp_composite_row(drow: u8[:], srow: const u8[:], fw: i64, blend_src: bool) {
    if blend_src {
        guard drow.len == srow.len else { return; }
        drow.move_from(srow);
        return;
    }
    for dx in fw {
        let p = dx * 4;
        guard p >= 0 && p + 4 <= srow.len && p + 4 <= drow.len else { return; }
        anim_blend_rgba_px(drow, p, srow[p], srow[p + 1], srow[p + 2], srow[p + 3]);
    }
}

fn webp_composite_rows(
    dst:       u8[:],
    src:       const u8[:],
    cw:        i64,
    fx:        i64,
    fy:        i64,
    fw:        i64,
    fh:        i64,
    blend_src: bool,
) {
    let span = fw * 4;
    for dy in fh {
        let d_off = ((fy + dy) * cw + fx) * 4;
        let d_end = d_off + span;
        let s_off = dy * span;
        let s_end = s_off + span;
        guard d_off >= 0 && d_off <= d_end && d_end <= dst.len else { return; }
        guard s_off >= 0 && s_off <= s_end && s_end <= src.len else { return; }
        webp_composite_row(dst[d_off..d_end], src[s_off..s_end], fw, blend_src);
    }
}

fn webp_composite_rect(canvas: AnimCanvas&, fx: i64, fy: i64, fw: i64, fh: i64, blend_src: bool) {
    let cw = canvas.width;
    let ch = canvas.height;
    guard fx >= 0 && fy >= 0 && fw > 0 && fh > 0 && fx + fw <= cw && fy + fh <= ch else { return; }
    let span = fw * 4;
    let dst = canvas.rgba[..];
    let src = canvas.scratch[..];
    guard dst.len >= cw * ch * 4 && src.len >= fh * span else { return; }
    webp_composite_rows(dst, src, cw, fx, fy, fw, fh, blend_src);
}

fn webp_parse_anmf_subchunks(
    src:       const u8[:],
    sub_start: i64,
    pay_end:   i64,
) -> i64, i64, bool, i64, i64, bool {
    var off = sub_start;
    var alph_off: i64 = 0;
    var alph_len: i64 = 0;
    while off < pay_end {
        let tag, c_off, c_sz, c_next, ok_c = webp_read_chunk(src, off, pay_end);
        guard ok_c else { return 0, 0, false, 0, 0, false; }
        if tag == WEBP_TAG_ALPH {
            guard alph_len == 0 else { return 0, 0, false, 0, 0, false; }
            alph_off = c_off;
            alph_len = c_sz;
        } else if tag == WEBP_TAG_VP8 {
            return c_off, c_sz, false, alph_off, alph_len, true;
        } else if tag == WEBP_TAG_VP8L {
            return c_off, c_sz, true, alph_off, alph_len, true;
        }
        off = c_next;
    }
    return 0, 0, false, 0, 0, false;
}

fn webp_next_static(
    dec:     AnimImageDecoder&,
    src:     const u8[:],
    canvas:  AnimCanvas&,
    vp8:     kometa_video::Vp8Decoder&,
    yuv_tmp: kometa_video::VideoFrame&,
    meta:    AnimFrameMeta&,
) -> DemuxStatus {
    let fw = dec.info.width;
    let fh = dec.info.height;
    let st = webp_decode_frame_pixels(
        src, dec.webp.static_off, dec.webp.static_len, dec.webp.static_is_vp8l,
        dec.webp.static_alph_off, dec.webp.static_alph_len, fw, fh, canvas, vp8, yuv_tmp,
    );
    if !st.ok() { return st; }
    webp_composite_rect(canvas, 0, 0, fw, fh, true);
    meta.width = fw;
    meta.height = fh;
    meta.delay_us = 0;
    meta.pts_us = dec.pts_us;
    meta.frame_index = dec.frame_idx;
    dec.frame_idx += 1;
    dec.ended = true;
    return DemuxStatus.Ok;
}

fn webp_decode_anmf(
    dec:      AnimImageDecoder&,
    src:      const u8[:],
    pay_off:  i64,
    pay_sz:   i64,
    next_off: i64,
    canvas:   AnimCanvas&,
    vp8:      kometa_video::Vp8Decoder&,
    yuv_tmp:  kometa_video::VideoFrame&,
    meta:     AnimFrameMeta&,
) -> DemuxStatus {
    guard pay_sz >= 16 && pay_off >= 0 && pay_off + pay_sz <= src.len else { return DemuxStatus.Corrupted; }
    let x2, ok0 = anim_read_u24_le(src, pay_off);
    let y2, ok1 = anim_read_u24_le(src, pay_off + 3);
    let wm1, ok2 = anim_read_u24_le(src, pay_off + 6);
    let hm1, ok3 = anim_read_u24_le(src, pay_off + 9);
    let dur, ok4 = anim_read_u24_le(src, pay_off + 12);
    guard ok0 && ok1 && ok2 && ok3 && ok4 else { return DemuxStatus.Corrupted; }
    let fx:     i64 = x2 * 2;
    let fy:     i64 = y2 * 2;
    let fw:     i64 = wm1 + 1;
    let fh:     i64 = hm1 + 1;
    let dur_ms: i64 = dur;
    let flags = src[pay_off + 15];
    let dispose_bg = (flags & 1) != 0;
    let blend_src = ((flags >> 1) & 1) != 0;
    guard fx >= 0 && fy >= 0 && fw > 0 && fh > 0 &&
        fx + fw <= dec.info.width && fy + fh <= dec.info.height else {
        return DemuxStatus.Corrupted;
    }
    let img_off, img_len, is_vp8l, alph_off, alph_len, ok_sub = webp_parse_anmf_subchunks(
        src, pay_off + 16, pay_off + pay_sz,
    );
    guard ok_sub else { return DemuxStatus.Corrupted; }
    let dst = webp_decode_frame_pixels(
        src, img_off, img_len, is_vp8l, alph_off, alph_len, fw, fh, canvas, vp8, yuv_tmp,
    );
    if !dst.ok() { return dst; }
    anim_apply_prev_dispose(dec, canvas);
    webp_composite_rect(canvas, fx, fy, fw, fh, blend_src);
    dec.prev_dispose = if dispose_bg { AnimDisposeMode.Background } else { AnimDisposeMode.None };
    dec.prev_clear_rgba = dec.webp.bg_rgba;
    dec.prev_x = fx;
    dec.prev_y = fy;
    dec.prev_w = fw;
    dec.prev_h = fh;
    meta.width = dec.info.width;
    meta.height = dec.info.height;
    meta.delay_us = dur_ms * 1000;
    meta.pts_us = dec.pts_us;
    meta.frame_index = dec.frame_idx;
    dec.pts_us += meta.delay_us;
    dec.frame_idx += 1;
    dec.pos = next_off;
    return DemuxStatus.Ok;
}

// Decodes and composites the next WebP frame into `canvas.rgba`, populating `meta`.
fn anim_webp_next_frame(
    dec:     AnimImageDecoder&,
    src:     const u8[:],
    canvas:  AnimCanvas&,
    vp8:     kometa_video::Vp8Decoder&,
    yuv_tmp: kometa_video::VideoFrame&,
    meta:    AnimFrameMeta&,
) -> DemuxStatus {
    guard dec.format == AnimImageFormat.Webp else { return DemuxStatus.InvalidHeader; }
    if dec.ended { return DemuxStatus.End; }
    if !dec.webp.has_anim { return webp_next_static(dec, src, canvas, vp8, yuv_tmp, meta); }
    let limit, ok_lim = webp_riff_limit(src);
    guard ok_lim else { return DemuxStatus.Corrupted; }
    var cur = dec.pos;
    while cur < limit {
        let tag, pay_off, pay_sz, next_off, ok_c = webp_read_chunk(src, cur, limit);
        guard ok_c else { return DemuxStatus.Corrupted; }
        if tag == WEBP_TAG_ANMF {
            return webp_decode_anmf(dec, src, pay_off, pay_sz, next_off, canvas, vp8, yuv_tmp, meta);
        }
        cur = next_off;
    }
    dec.pos = limit;
    dec.ended = true;
    return DemuxStatus.End;
}

// Resets `dec` and `canvas` back to frame 0 for loop replay.
fn anim_webp_reset(dec: AnimImageDecoder&, canvas: AnimCanvas&) {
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
    if canvas.rgba.len > 0 { fill(canvas.rgba[..], 0); }
    if canvas.prev_rgba.len > 0 { fill(canvas.prev_rgba[..], 0); }
}
