// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Unified sans-IO animated image decoder facade (`GIF`, `APNG`, `WebP`) for `anser` and `kometa-tv`.
namespace kometa_tv;

// Detects the animated image container format from leading magic bytes.
fn anim_probe(src: const u8[:]) -> AnimImageFormat {
    if anim_gif_probe(src) { return AnimImageFormat.Gif; }
    if anim_png_probe(src) { return AnimImageFormat.Apng; }
    if anim_webp_probe(src) { return AnimImageFormat.Webp; }
    return AnimImageFormat.Unknown;
}

// Probes `src` and parses container metadata into `dec` without allocating `AnimCanvas` buffers.
fn anim_init_meta(dec: AnimImageDecoder&, src: const u8[:]) -> AnimImageInfo, DemuxStatus {
    let fmt = anim_probe(src);
    if fmt == AnimImageFormat.Gif { return anim_gif_init_meta(dec, src); }
    if fmt == AnimImageFormat.Apng { return anim_apng_init_meta(dec, src); }
    if fmt == AnimImageFormat.Webp { return anim_webp_init_meta(dec, src); }
    dec.format = AnimImageFormat.Unknown;
    dec.info = AnimImageInfo {};
    return dec.info, DemuxStatus.InvalidHeader;
}

// Probes `src`, parses container metadata, and initializes `dec` and `canvas`.
fn anim_init(dec: AnimImageDecoder&, src: const u8[:], canvas: AnimCanvas&) -> AnimImageInfo, DemuxStatus {
    let fmt = anim_probe(src);
    if fmt == AnimImageFormat.Gif { return anim_gif_init(dec, src, canvas); }
    if fmt == AnimImageFormat.Apng { return anim_apng_init(dec, src, canvas); }
    if fmt == AnimImageFormat.Webp { return anim_webp_init(dec, src, canvas); }
    dec.format = AnimImageFormat.Unknown;
    dec.info = AnimImageInfo {};
    return dec.info, DemuxStatus.InvalidHeader;
}

// Decodes and composites the next frame into `canvas.rgba`, populating `meta`.
fn anim_next_frame(
    dec:     AnimImageDecoder&,
    src:     const u8[:],
    canvas:  AnimCanvas&,
    vp8:     kometa_video::Vp8Decoder&,
    yuv_tmp: kometa_video::VideoFrame&,
    meta:    AnimFrameMeta&,
) -> DemuxStatus {
    if dec.format == AnimImageFormat.Gif { return anim_gif_next_frame(dec, src, canvas, meta); }
    if dec.format == AnimImageFormat.Apng { return anim_apng_next_frame(dec, src, canvas, meta); }
    if dec.format == AnimImageFormat.Webp { return anim_webp_next_frame(dec, src, canvas, vp8, yuv_tmp, meta); }
    return DemuxStatus.InvalidHeader;
}

// Resets `dec` and `canvas` back to frame 0 for loop replay.
fn anim_reset(dec: AnimImageDecoder&, canvas: AnimCanvas&) {
    if dec.format == AnimImageFormat.Gif {
        anim_gif_reset(dec, canvas);
    } else if dec.format == AnimImageFormat.Apng {
        anim_apng_reset(dec, canvas);
    } else if dec.format == AnimImageFormat.Webp {
        anim_webp_reset(dec, canvas);
    }
}
