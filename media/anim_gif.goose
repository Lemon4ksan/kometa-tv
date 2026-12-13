// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Streaming GIF87a / GIF89a frame decoder and RGBA8 canvas compositor.
namespace kometa_tv;

fn anim_gif_probe(src: const u8[:]) -> bool {
    guard src.len >= 6 else { return false; }
    let hdr = src[0..6];
    return hdr == "GIF87a" || hdr == "GIF89a";
}

fn gif_skip_subblocks(src: const u8[:], pos: i64&) -> bool {
    var p = pos;
    let n = src.len;
    while p >= 0 && p < n {
        let blen: i64 = src[p];
        p += 1;
        if blen == 0 {
            pos = p;
            return true;
        }
        guard p + blen <= n else { return false; }
        p += blen;
    }
    return false;
}

fn gif_try_netscape_loop(src: const u8[:], p: i64&, loop_cnt: i32&) -> bool, bool {
    guard p >= 0 && p < src.len else { return false, false; }
    let app_len: i64 = src[p];
    p += 1;
    guard p + app_len <= src.len else { return false, false; }
    let is_net = app_len == 11 &&
        (src[p..p + 11] == "NETSCAPE2.0" || src[p..p + 11] == "ANIMEXTS1.0");
    p += app_len;
    var parsed = false;
    if is_net && p + 4 <= src.len && src[p] == 3 && src[p + 1] == 1 {
        let lval, ok_l = anim_read_u16_le(src, p + 2);
        if ok_l {
            loop_cnt = lval as! i32;
            parsed = true;
        }
    }
    return gif_skip_subblocks(src, p), parsed;
}

fn gif_frame_delay_us(has_gce: bool, delay_cs: i32) -> i64 {
    if has_gce && delay_cs > 0 { return delay_cs * 10000; }
    return 100000;
}

fn gif_scan_skip_gce(
    src:       const u8[:],
    p:         i64&,
    has_alpha: bool&,
    has_gce:   bool&,
    delay_cs:  i32&,
) -> bool {
    var sp = p;
    guard sp < src.len else { return false; }
    let blen: i64 = src[sp];
    if blen >= 4 && sp + 5 <= src.len {
        let packed: i32 = src[sp + 1];
        let disp = (packed >> 2) & 7;
        if (packed & 1) != 0 || disp == 2 { has_alpha = true; }
        let d_u, ok_d = anim_read_u16_le(src, sp + 2);
        has_gce = true;
        delay_cs = if ok_d { d_u as! i32 } else { 0 };
    }
    return gif_skip_subblocks(src, p);
}

fn gif_scan_image_skip(src: const u8[:], p: i64&) -> bool {
    guard p + 9 <= src.len else { return false; }
    let packed = src[p + 8];
    var cur = p + 9;
    if (packed & 0x80) != 0 {
        let lct_sz: i64 = (1 as i64) << ((packed & 7) + 1);
        cur += lct_sz * 3;
    }
    guard cur < src.len else { return false; }
    cur += 1;
    guard gif_skip_subblocks(src, cur) else { return false; }
    p = cur;
    return true;
}

fn gif_scan_ext_step(
    src:          const u8[:],
    p:            i64&,
    lcnt:         i32&,
    saw_netscape: bool&,
    has_alpha:    bool&,
    has_gce:      bool&,
    delay_cs:     i32&,
) -> bool {
    guard p >= 0 && p < src.len else { return false; }
    let label = src[p];
    p += 1;
    if label == 0xF9 { return gif_scan_skip_gce(src, p, has_alpha, has_gce, delay_cs); }
    if label == 0xFF {
        var tmp_loop: i32 = 0;
        let ok_app, got_loop = gif_try_netscape_loop(src, p, tmp_loop);
        guard ok_app else { return false; }
        if !saw_netscape && got_loop {
            lcnt = tmp_loop;
            saw_netscape = true;
        }
        return true;
    }
    return gif_skip_subblocks(src, p);
}

fn gif_scan_tag_step(
    src:          const u8[:],
    tag:          u8,
    p:            i64&,
    fcnt:         i32&,
    lcnt:         i32&,
    saw_netscape: bool&,
    has_alpha:    bool&,
    has_gce:      bool&,
    delay_cs:     i32&,
    total_us:     i64&,
) -> bool {
    if tag == 0x2C {
        if !gif_scan_image_skip(src, p) { return false; }
        fcnt += 1;
        total_us += gif_frame_delay_us(has_gce, delay_cs);
        has_gce = false;
        delay_cs = 0;
        return true;
    }
    if tag == 0x21 {
        return gif_scan_ext_step(src, p, lcnt, saw_netscape, has_alpha, has_gce, delay_cs);
    }
    return false;
}

fn gif_scan_stream(
    src:       const u8[:],
    start:     i64,
    frame_cnt: i32&,
    loop_cnt:  i32&,
    has_alpha: bool&,
    total_us:  i64&,
) {
    var p = start;
    var saw_netscape = false;
    var has_gce = false;
    var delay_cs: i32 = 0;
    var acc_us:   i64 = 0;
    var fcnt:     i32 = 0;
    var lcnt:     i32 = 0;
    let n = src.len;
    while p >= 0 && p < n {
        let tag = src[p];
        p += 1;
        if tag == 0x3B { break; }
        if !gif_scan_tag_step(src, tag, p, fcnt, lcnt, saw_netscape, has_alpha, has_gce, delay_cs, acc_us) {
            break;
        }
    }
    frame_cnt = if fcnt > 0 { fcnt } else { 1 };
    loop_cnt = if saw_netscape { lcnt } else { 1 };
    total_us = if fcnt > 1 { acc_us } else { 0 };
}

fn anim_gif_init_meta(dec: AnimImageDecoder&, src: const u8[:]) -> AnimImageInfo, DemuxStatus {
    dec = AnimImageDecoder { .. };
    guard anim_gif_probe(src) && src.len >= 13 else { return AnimImageInfo {}, DemuxStatus.InvalidHeader; }
    let w_u, ok_w = anim_read_u16_le(src, 6);
    let h_u, ok_h = anim_read_u16_le(src, 8);
    let w: i64 = w_u;
    let h: i64 = h_u;
    guard ok_w && ok_h && anim_valid_dims(w, h) else { return AnimImageInfo {}, DemuxStatus.InvalidHeader; }
    let packed = src[10];
    let bg_idx = src[11];
    var p: i64 = 13;
    dec.gif.bg_idx = bg_idx;
    if (packed & 0x80) != 0 {
        let gct_cnt:   i32 = 1 << ((packed & 7) + 1);
        let gct_bytes: i64 = gct_cnt * 3;
        guard p + gct_bytes <= src.len else { return AnimImageInfo {}, DemuxStatus.InvalidHeader; }
        dec.gif.has_gct = true;
        dec.gif.gct_cnt = gct_cnt;
        dec.gif.gct[0..gct_bytes].move_from(src[p..p + gct_bytes]);
        p += gct_bytes;
    }

    var fcnt: i32 = 1;
    var lcnt: i32 = 1;
    var has_alpha = false;
    var total_us: i64 = 0;
    gif_scan_stream(src, p, fcnt, lcnt, has_alpha, total_us);

    dec.format = AnimImageFormat.Gif;
    dec.data_start = p;
    dec.pos = p;
    dec.info = AnimImageInfo {
        format:      AnimImageFormat.Gif,
        width:       w,
        height:      h,
        loop_count:  lcnt,
        frame_count: fcnt,
        duration_us: total_us,
        has_alpha:   has_alpha,
    };
    return dec.info, DemuxStatus.Ok;
}

fn anim_gif_init(dec: AnimImageDecoder&, src: const u8[:], canvas: AnimCanvas&) -> AnimImageInfo, DemuxStatus {
    let info, st = anim_gif_init_meta(dec, src);
    guard ok(st) else { return AnimImageInfo {}, st; }
    let cst = anim_init_canvas(canvas, info.width, info.height, 0);
    guard ok(cst) else { return AnimImageInfo {}, cst; }
    return info, DemuxStatus.Ok;
}

fn anim_gif_reset(dec: AnimImageDecoder&, canvas: AnimCanvas&) {
    dec.pos = dec.data_start;
    dec.frame_idx = 0;
    dec.pts_us = 0;
    dec.ended = false;
    dec.prev_dispose = AnimDisposeMode.None;
    dec.gif.has_gce = false;
    dec.gif.delay_cs = 0;
    dec.gif.dispose = 0;
    dec.gif.has_trans = false;
    anim_ensure_u8_len(canvas.rgba, canvas.width * canvas.height * 4, 0);
    anim_ensure_u8_len(canvas.prev_rgba, canvas.width * canvas.height * 4, 0);
}

fn gif_parse_gce_block(dec: AnimImageDecoder&, src: const u8[:], p: i64&) -> bool {
    guard p >= 0 && p < src.len else { return false; }
    let blen: i64 = src[p];
    if blen >= 4 && p + 5 <= src.len {
        let packed: i32 = src[p + 1];
        let delay_u, ok_d = anim_read_u16_le(src, p + 2);
        let delay_i: i32 = if ok_d { delay_u as! i32 } else { 0 };
        dec.gif.has_gce = true;
        dec.gif.dispose = (packed >> 2) & 7;
        dec.gif.has_trans = (packed & 1) != 0;
        dec.gif.delay_cs = delay_i;
        dec.gif.trans_idx = src[p + 4];
    }
    return gif_skip_subblocks(src, p);
}

fn gif_paint_row(
    drow:      u8[:],
    srow:      const u8[:],
    x_start:   i64,
    x_end:     i64,
    ix:        i64,
    pal:       const u8[:],
    pal_lim:   i64,
    has_trans: bool,
    trans_idx: u8,
) {
    for cx in x_start..x_end {
        let sx = cx - ix;
        let idx = srow[sx];
        if has_trans && idx == trans_idx { continue; }
        let idx_i: i64 = idx;
        if idx_i >= pal_lim { continue; }
        let po = idx_i * 3;
        let doff = cx * 4;
        drow[doff] = pal[po];
        drow[doff + 1] = pal[po + 1];
        drow[doff + 2] = pal[po + 2];
        drow[doff + 3] = 255;
    }
}

fn gif_paint_indices(
    dst:       u8[:],
    cw:        i64,
    ch:        i64,
    ix:        i64,
    iy:        i64,
    iw:        i64,
    ih:        i64,
    indices:   const u8[:],
    pal:       const u8[:],
    pal_cnt:   i32,
    has_trans: bool,
    trans_idx: u8,
) {
    guard iw > 0 && ih > 0 && cw > 0 && ch > 0 else { return; }
    guard indices.len >= iw * ih && dst.len >= cw * ch * 4 else { return; }
    let pal_cnt_64: i64 = pal_cnt;
    let pal_lim:    i64 = min(pal_cnt_64, pal.len / 3);
    guard pal_lim > 0 else { return; }
    let x_start = max(0, ix);
    let x_end = min(cw, ix + iw);
    let y_start = max(0, iy);
    let y_end = min(ch, iy + ih);
    guard x_start < x_end && y_start < y_end else { return; }
    for cy in y_start..y_end {
        let y = cy - iy;
        let srow = indices[y * iw..y * iw + iw];
        let drow_off = cy * cw * 4;
        let drow = dst[drow_off..drow_off + cw * 4];
        gif_paint_row(drow, srow, x_start, x_end, ix, pal, pal_lim, has_trans, trans_idx);
    }
}

fn gif_read_lct(src: const u8[:], cur: i64&, packed: u8, lct: u8[768]&, lct_cnt: i32&) -> bool, bool {
    if (packed & 0x80) == 0 { return false, true; }
    let cnt:   i32 = 1 << ((packed & 7) + 1);
    let bytes: i64 = cnt * 3;
    guard cur + bytes <= src.len else { return false, false; }
    lct[0..bytes].move_from(src[cur..cur + bytes]);
    cur += bytes;
    lct_cnt = cnt;
    return true, true;
}

struct GifImageDesc {
    ix:      i64  = 0,
    iy:      i64  = 0,
    iw:      i64  = 0,
    ih:      i64  = 0,
    packed:  u8   = 0,
    use_lct: bool = false,
    lct_cnt: i32  = 0,
    min_cs:  i32  = 0,
}

fn gif_parse_img_hdr(
    src:    const u8[:],
    cur:    i64&,
    canvas: const AnimCanvas&,
    lct:    u8[768]&,
) -> GifImageDesc, bool {
    var d = GifImageDesc {};
    guard cur + 9 <= src.len else { return d, false; }
    let ix_u, _ = anim_read_u16_le(src, cur);
    let iy_u, _ = anim_read_u16_le(src, cur + 2);
    let iw_u, _ = anim_read_u16_le(src, cur + 4);
    let ih_u, _ = anim_read_u16_le(src, cur + 6);
    d.ix = ix_u;
    d.iy = iy_u;
    d.iw = iw_u;
    d.ih = ih_u;
    d.packed = src[cur + 8];
    cur += 9;
    guard d.iw > 0 && d.ih > 0 && d.iw <= canvas.width && d.ih <= canvas.height &&
        d.iw * d.ih <= kometa_video::MAX_VIDEO_PIXELS else {
        return d, false;
    }
    let use_lct, ok_lct = gif_read_lct(src, cur, d.packed, lct, d.lct_cnt);
    guard ok_lct && cur < src.len else { return d, false; }
    d.use_lct = use_lct;
    d.min_cs = src[cur];
    cur += 1;
    return d, true;
}

fn gif_decode_img_pixels(min_cs: i32, iw: i64, ih: i64, interlace: bool, canvas: AnimCanvas&) -> bool {
    let lzw_err = kometa_video::gif_lzw_decode(min_cs, canvas.idat_buf[..], canvas.decode_buf, iw * ih);
    guard kometa_video::ok(lzw_err) && canvas.decode_buf.len >= iw * ih else { return false; }
    if !interlace { return true; }
    let di_err = kometa_video::gif_deinterlace(canvas.decode_buf[..], iw, ih, canvas.scratch);
    return kometa_video::ok(di_err);
}

fn gif_commit_frame_meta(dec: AnimImageDecoder&, canvas: const AnimCanvas&, d: const GifImageDesc&, disp: i32, meta: AnimFrameMeta&) {
    dec.prev_x = d.ix;
    dec.prev_y = d.iy;
    dec.prev_w = d.iw;
    dec.prev_h = d.ih;
    dec.prev_clear_rgba = 0;
    dec.prev_dispose = if disp == 2 {
        AnimDisposeMode.Background
    } else if disp == 3 {
        AnimDisposeMode.Previous
    } else {
        AnimDisposeMode.None
    };

    let delay_cs: i64 = if dec.gif.has_gce { dec.gif.delay_cs } else { 0 };
    let delay_us: i64 = if delay_cs > 0 { delay_cs * 10000 } else { 100000 };
    meta = AnimFrameMeta {
        width:       canvas.width,
        height:      canvas.height,
        delay_us:    delay_us,
        pts_us:      dec.pts_us,
        frame_index: dec.frame_idx,
    };
    dec.pts_us += delay_us;
    dec.frame_idx += 1;
    dec.gif.has_gce = false;
    dec.gif.delay_cs = 0;
    dec.gif.dispose = 0;
    dec.gif.has_trans = false;
}

fn gif_decode_image_desc(
    dec:    AnimImageDecoder&,
    src:    const u8[:],
    p:      i64&,
    canvas: AnimCanvas&,
    meta:   AnimFrameMeta&,
) -> DemuxStatus {
    var cur = p;
    var lct: u8[768] = [0; 768];
    let d, ok_hdr = gif_parse_img_hdr(src, cur, canvas, lct);
    guard ok_hdr else { return DemuxStatus.Corrupted; }

    canvas.idat_buf.clear();
    guard kometa_video::gif_read_subblocks(src, cur, canvas.idat_buf) else { return DemuxStatus.Corrupted; }
    p = cur;

    let interlace = (d.packed & 0x40) != 0;
    guard gif_decode_img_pixels(d.min_cs, d.iw, d.ih, interlace, canvas) else { return DemuxStatus.Corrupted; }

    anim_apply_prev_dispose(dec, canvas);
    let disp = if dec.gif.has_gce { dec.gif.dispose } else { 0 };
    if disp == 3 { anim_save_prev_rect(canvas, d.ix, d.iy, d.iw, d.ih); }

    let px_src = if interlace { canvas.scratch[..] } else { canvas.decode_buf[..] };
    if d.use_lct {
        gif_paint_indices(
            canvas.rgba[..], canvas.width, canvas.height, d.ix, d.iy, d.iw, d.ih,
            px_src, lct[..], d.lct_cnt, dec.gif.has_trans, dec.gif.trans_idx,
        );
    } else {
        gif_paint_indices(
            canvas.rgba[..], canvas.width, canvas.height, d.ix, d.iy, d.iw, d.ih,
            px_src, dec.gif.gct[..], dec.gif.gct_cnt, dec.gif.has_trans, dec.gif.trans_idx,
        );
    }
    gif_commit_frame_meta(dec, canvas, d, disp, meta);
    return DemuxStatus.Ok;
}

fn anim_gif_next_frame(
    dec:    AnimImageDecoder&,
    src:    const u8[:],
    canvas: AnimCanvas&,
    meta:   AnimFrameMeta&,
) -> DemuxStatus {
    if dec.ended { return DemuxStatus.End; }
    var p = dec.pos;
    let n = src.len;
    while p >= 0 && p < n {
        let tag = src[p];
        p += 1;
        if tag == 0x3B {
            dec.pos = p;
            dec.ended = true;
            return DemuxStatus.End;
        }
        if tag == 0x2C {
            let st = gif_decode_image_desc(dec, src, p, canvas, meta);
            dec.pos = p;
            return st;
        }
        guard tag == 0x21 && p < n else { return DemuxStatus.Corrupted; }
        let label = src[p];
        p += 1;
        let ok_skip = if label == 0xF9 {
            gif_parse_gce_block(dec, src, p)
        } else {
            gif_skip_subblocks(src, p)
        };
        guard ok_skip else { return DemuxStatus.Corrupted; }
    }
    dec.pos = p;
    dec.ended = true;
    return DemuxStatus.End;
}
