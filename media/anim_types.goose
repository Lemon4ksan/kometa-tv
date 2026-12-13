// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Shared types, disposal snapshots, and RGBA compositing helpers for animated images.
namespace kometa_tv;

enum AnimImageFormat {
    Unknown,
    Gif,
    Apng,
    Webp,
}

enum AnimDisposeMode {
    None,
    Background,
    Previous,
}

enum AnimBlendMode {
    Source,
    Over,
}

struct AnimImageInfo {
    format:      AnimImageFormat = AnimImageFormat.Unknown,
    width:       i64             = 0,
    height:      i64             = 0,
    loop_count:  i32             = 0,
    frame_count: i32             = 0,
    duration_us: i64             = 0,
    has_alpha:   bool            = false,
}

struct AnimFrameMeta {
    width:       i64 = 0,
    height:      i64 = 0,
    delay_us:    i64 = 0,
    pts_us:      i64 = 0,
    frame_index: i32 = 0,
}

root struct AnimCanvas {
    width:      i64     = 0,
    height:     i64     = 0,
    bg_rgba:    u32     = 0,
    rgba:       u8[>..] = [],
    prev_rgba:  u8[>..] = [],
    scratch:    u8[>..] = [],
    decode_buf: u8[>..] = [],
    idat_buf:   u8[>..] = [],
}

struct AnimPngMeta {
    bit_depth:      i32     = 0,
    color_type:     i32     = 0,
    interlace:      i32     = 0,
    plte_cnt:       i32     = 0,
    plte:           u8[768] = [0; 768],
    trns_cnt:       i32     = 0,
    trns:           u8[256] = [0; 256],
    trns_rgb_valid: bool    = false,
    trns_r:         u16     = 0,
    trns_g:         u16     = 0,
    trns_b:         u16     = 0,
    saw_actl:       bool    = false,
    num_plays:      i32     = 0,
    num_frames:     i32     = 0,
    idat_consumed:  bool    = false,
    fctl_ready:     bool    = false,
    fx:             i64     = 0,
    fy:             i64     = 0,
    fw:             i64     = 0,
    fh:             i64     = 0,
    delay_num:      i32     = 0,
    delay_den:      i32     = 0,
    dispose_op:     i32     = 0,
    blend_op:       i32     = 0,
}

struct AnimGifMeta {
    has_gct:   bool    = false,
    gct_cnt:   i32     = 0,
    gct:       u8[768] = [0; 768],
    bg_idx:    u8      = 0,
    has_gce:   bool    = false,
    delay_cs:  i32     = 0,
    dispose:   i32     = 0,
    has_trans: bool    = false,
    trans_idx: u8      = 0,
}

struct AnimWebpMeta {
    has_vp8x:        bool = false,
    has_anim:        bool = false,
    has_alpha:       bool = false,
    bg_rgba:         u32  = 0,
    first_chunk_off: i64  = 0,
    static_off:      i64  = 0,
    static_len:      i64  = 0,
    static_is_vp8l:  bool = false,
    static_alph_off: i64  = 0,
    static_alph_len: i64  = 0,
}

struct AnimImageDecoder {
    format:          AnimImageFormat = AnimImageFormat.Unknown,
    info:            AnimImageInfo   = AnimImageInfo {},
    pos:             i64             = 0,
    data_start:      i64             = 0,
    frame_idx:       i32             = 0,
    pts_us:          i64             = 0,
    ended:           bool            = false,
    prev_dispose:    AnimDisposeMode = AnimDisposeMode.None,
    prev_clear_rgba: u32             = 0,
    prev_x:          i64             = 0,
    prev_y:          i64             = 0,
    prev_w:          i64             = 0,
    prev_h:          i64             = 0,
    gif:             AnimGifMeta     = AnimGifMeta {},
    png:             AnimPngMeta     = AnimPngMeta {},
    webp:            AnimWebpMeta    = AnimWebpMeta {},
}

inline fn anim_pack_rgba(r: u8, g: u8, b: u8, a: u8) -> u32 {
    let ru: u32 = r;
    let gu: u32 = g;
    let bu: u32 = b;
    let au: u32 = a;
    return (ru << 24) | (gu << 16) | (bu << 8) | au;
}

fn anim_read_u16_le(src: const u8[:], off: i64) -> u32, bool {
    guard off >= 0 && off + 2 <= src.len else { return 0, false; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    return b0 | (b1 << 8), true;
}

fn anim_read_u16_be(src: const u8[:], off: i64) -> u32, bool {
    guard off >= 0 && off + 2 <= src.len else { return 0, false; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    return (b0 << 8) | b1, true;
}

fn anim_read_u24_le(src: const u8[:], off: i64) -> u32, bool {
    guard off >= 0 && off + 3 <= src.len else { return 0, false; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    return b0 | (b1 << 8) | (b2 << 16), true;
}

fn anim_read_u32_le(src: const u8[:], off: i64) -> u32, bool {
    guard off >= 0 && off + 4 <= src.len else { return 0, false; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    let b3: u32 = src[off + 3];
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24), true;
}

fn anim_read_u32_be(src: const u8[:], off: i64) -> u32, bool {
    guard off >= 0 && off + 4 <= src.len else { return 0, false; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    let b3: u32 = src[off + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3, true;
}

fn anim_ensure_u8_len(buf: u8[>..]&, need: i64, fill_v: u8) {
    if need <= 0 {
        buf.clear();
        return;
    }
    if buf.len != need {
        buf.clear();
        buf.resize(need, fill_v);
        return;
    }
    fill(buf[..], fill_v);
}

// Validates image dimensions against software decoder safety bounds.
fn anim_valid_dims(w: i64, h: i64) -> bool {
    return w > 0 && h > 0 && w <= kometa_video::MAX_VIDEO_WIDTH &&
        h <= kometa_video::MAX_VIDEO_HEIGHT && w * h <= kometa_video::MAX_VIDEO_PIXELS;
}

// Allocates or clears `canvas` pixel and previous-frame snapshot storage for `(w, h)`.
fn anim_init_canvas(canvas: AnimCanvas&, w: i64, h: i64, bg_rgba: u32) -> DemuxStatus {
    guard anim_valid_dims(w, h) else { return DemuxStatus.InvalidHeader; }
    let need = w * h * 4;
    canvas.width = w;
    canvas.height = h;
    canvas.bg_rgba = bg_rgba;
    anim_ensure_u8_len(canvas.rgba, need, 0);
    anim_ensure_u8_len(canvas.prev_rgba, need, 0);
    return DemuxStatus.Ok;
}

fn anim_clamp_rect(cw: i64, ch: i64, rx: i64, ry: i64, rw: i64, rh: i64) -> i64, i64, i64, i64 {
    if cw <= 0 || ch <= 0 || rw <= 0 || rh <= 0 { return 0, 0, 0, 0; }
    let x0 = if rx < 0 { 0 } else { rx };
    let y0 = if ry < 0 { 0 } else { ry };
    let x1 = if rx + rw > cw { cw } else { rx + rw };
    let y1 = if ry + rh > ch { ch } else { ry + rh };
    if x1 <= x0 || y1 <= y0 { return 0, 0, 0, 0; }
    return x0, y0, x1 - x0, y1 - y0;
}

// Fills an `[rx..rx+rw, ry..ry+rh)` rectangle inside packed `RGBA8` storage with `rgba32`.
fn anim_clear_rect(buf: u8[:], cw: i64, ch: i64, rx: i64, ry: i64, rw: i64, rh: i64, rgba32: u32) {
    let x0, y0, w, h = anim_clamp_rect(cw, ch, rx, ry, rw, rh);
    guard w > 0 && h > 0 && buf.len >= cw * ch * 4 else { return; }
    let r = ((rgba32 >> 24) & 255) as! u8;
    let g = ((rgba32 >> 16) & 255) as! u8;
    let b = ((rgba32 >> 8) & 255) as! u8;
    let a = (rgba32 & 255) as! u8;
    for dy in h {
        let row_off = ((y0 + dy) * cw + x0) * 4;
        let row_end = row_off + w * 4;
        guard row_off >= 0 && row_end <= buf.len else { return; }
        let row = buf[row_off..row_end];
        for dx in w {
            let p = dx * 4;
            row[p] = r;
            row[p + 1] = g;
            row[p + 2] = b;
            row[p + 3] = a;
        }
    }
}

// Copies a rectangle between identical-stride packed `RGBA8` canvas buffers.
fn anim_copy_rect(dst: u8[:], src: const u8[:], cw: i64, ch: i64, rx: i64, ry: i64, rw: i64, rh: i64) {
    let x0, y0, w, h = anim_clamp_rect(cw, ch, rx, ry, rw, rh);
    guard w > 0 && h > 0 && dst.len >= cw * ch * 4 && src.len >= cw * ch * 4 else { return; }
    let span = w * 4;
    for dy in h {
        let off = ((y0 + dy) * cw + x0) * 4;
        let end = off + span;
        guard off >= 0 && end <= dst.len && end <= src.len else { return; }
        dst[off..end].move_from(src[off..end]);
    }
}

// Snapshots `(rx, ry, rw, rh)` from `canvas.rgba` into `canvas.prev_rgba` prior to rendering.
fn anim_save_prev_rect(canvas: AnimCanvas&, rx: i64, ry: i64, rw: i64, rh: i64) {
    anim_copy_rect(canvas.prev_rgba[..], canvas.rgba[..], canvas.width, canvas.height, rx, ry, rw, rh);
}

// Applies the pending disposal mode of the previously rendered frame to `canvas.rgba`.
fn anim_apply_prev_dispose(dec: AnimImageDecoder&, canvas: AnimCanvas&) {
    if dec.prev_dispose == AnimDisposeMode.Background {
        anim_clear_rect(
            canvas.rgba[..], canvas.width, canvas.height,
            dec.prev_x, dec.prev_y, dec.prev_w, dec.prev_h, dec.prev_clear_rgba,
        );
    } else if dec.prev_dispose == AnimDisposeMode.Previous {
        anim_copy_rect(
            canvas.rgba[..], canvas.prev_rgba[..], canvas.width, canvas.height,
            dec.prev_x, dec.prev_y, dec.prev_w, dec.prev_h,
        );
    }
    dec.prev_dispose = AnimDisposeMode.None;
}

// Porter-Duff straight-alpha OVER composite onto one RGBA8 destination pixel.
inline fn anim_blend_rgba_px(dst: u8[:], off: i64, sr: u8, sg: u8, sb: u8, sa: u8) {
    guard off >= 0 && off + 4 <= dst.len else { return; }
    if sa == 0 { return; }
    if sa == 255 || dst[off + 3] == 0 {
        dst[off] = sr;
        dst[off + 1] = sg;
        dst[off + 2] = sb;
        dst[off + 3] = sa;
        return;
    }
    let sai: i32 = sa;
    let dai: i32 = dst[off + 3];
    let inv_a = 255 - sai;
    let da_inv = dai * inv_a;
    let sa255 = sai * 255;
    let out_a_num = sa255 + da_inv;
    let out_a = (out_a_num + 127) / 255;
    let half = out_a_num >> 1;
    let sri: i32 = sr;
    let sgi: i32 = sg;
    let sbi: i32 = sb;
    let dri: i32 = dst[off];
    let dgi: i32 = dst[off + 1];
    let dbi: i32 = dst[off + 2];
    let or = (sri * sa255 + dri * da_inv + half) / out_a_num;
    let og = (sgi * sa255 + dgi * da_inv + half) / out_a_num;
    let ob = (sbi * sa255 + dbi * da_inv + half) / out_a_num;
    dst[off] = clamp(or, 0, 255) as! u8;
    dst[off + 1] = clamp(og, 0, 255) as! u8;
    dst[off + 2] = clamp(ob, 0, 255) as! u8;
    dst[off + 3] = clamp(out_a, 0, 255) as! u8;
}
