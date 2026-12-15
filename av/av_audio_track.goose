// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// On-demand alternate audio track demuxing and decoding for multi-track MKV/WebM and MP4 containers.
namespace kometa_av;

enum AltAudioMode {
    None,
    Webm,
    Mp4,
}

enum AltAudioStatus {
    Ok,
    PcmFrame,
    Eos,
    Error,
}

// Holds an open container audio track decoder independent of the primary `DeckSource`.
struct AltAudioTrack {
    active:      bool                          = false,
    mode:        AltAudioMode                  = AltAudioMode.None,
    eos:         bool                          = false,
    webm_cur:    kometa_tv::WebmVideoCursor    = kometa_tv::WebmVideoCursor { .. },
    webm_track:  kometa_tv::WebmAudioTrackInfo = kometa_tv::WebmAudioTrackInfo { .. },
    mp4_track:   kometa_tv::Mp4AudioTrackInfo  = kometa_tv::Mp4AudioTrackInfo { .. },
    mp4_pos:     i64                           = 0,
    mp4_ts:      u32                           = 0,
    sample_rate: u32                           = 0,
    channels:    u8                            = 0,
    mp4_samples: kometa_tv::VideoPacket[>..]   = [],
}

// Releases buffers and resets `alt` back to an inactive state.
fn alt_audio_close(alt: AltAudioTrack&) {
    alt.active = false;
    alt.mode = AltAudioMode.None;
    alt.eos = false;
    alt.webm_cur = kometa_tv::WebmVideoCursor { .. };
    alt.mp4_samples.clear();
    alt.mp4_pos = 0;
    alt.mp4_ts = 0;
    alt.sample_rate = 0;
    alt.channels = 0;
}

fn alt_webm_synth_opus_head(tr: const kometa_tv::WebmAudioTrackInfo&, out: u8[19]&) {
    let magic = "OpusHead";
    for i in 8 { out[i] = magic[i]; }
    let ch: u8  = if tr.channels >= 1 && tr.channels <= 2 { tr.channels as! u8 } else { 2 };
    let sr: u32 = if tr.sample_rate > 0 { tr.sample_rate } else { 48000 };
    out[8] = 1;
    out[9] = ch;
    out[10] = 0;
    out[11] = 0;
    out[12] = (sr & 0xFF) as! u8;
    out[13] = ((sr >> 8) & 0xFF) as! u8;
    out[14] = ((sr >> 16) & 0xFF) as! u8;
    out[15] = ((sr >> 24) & 0xFF) as! u8;
    out[16] = 0;
    out[17] = 0;
    out[18] = 0;
}

fn alt_webm_flac_streaminfo(cp: const u8[:]) -> const u8[:], bool {
    if cp.len >= 42 && cp[0] == 'f' && cp[1] == 'L' && cp[2] == 'a' && cp[3] == 'C' {
        return cp[8..42], true;
    }
    if cp.len >= 34 {
        return cp[0..34], true;
    }
    return cp[0..0], false;
}

fn alt_channels_u8(channels: u32) -> u8 {
    return if channels > 0 && channels <= 255 { channels as! u8 } else { 2 };
}

fn alt_webm_codec_private(tr: const kometa_tv::WebmAudioTrackInfo&, src: const u8[:]) -> const u8[:] {
    let cp_off = tr.codec_private_off;
    let cp_len = tr.codec_private_len;
    if cp_len > 0 && cp_off >= 0 && cp_off + cp_len <= src.len {
        return src[cp_off..cp_off + cp_len];
    }
    return src[0..0];
}

fn alt_init_webm_opus(
    dec: kometa_codec::AudioDecoder&,
    tr:  const kometa_tv::WebmAudioTrackInfo&,
    cp:  const u8[:],
) -> bool {
    if cp.len >= 19 {
        return dec.init_raw_opus(cp).ok();
    }
    var synth: u8[19] = [0; 19];
    alt_webm_synth_opus_head(tr, synth);
    return dec.init_raw_opus(synth[..]).ok();
}

fn alt_init_webm_vorbis(dec: kometa_codec::AudioDecoder&, cp: const u8[:]) -> bool {
    let p0, ok0 = kometa::vorbis_header_packet(cp, 0);
    let p1, ok1 = kometa::vorbis_header_packet(cp, 1);
    let p2, ok2 = kometa::vorbis_header_packet(cp, 2);
    guard ok0 && ok1 && ok2 else { return false; }
    return dec.init_raw_vorbis(p0, p1, p2).ok();
}

fn alt_init_webm_simple(
    dec:   kometa_codec::AudioDecoder&,
    cid:   const u8[:],
    sr:    u32,
    ch_u8: u8,
    cp:    const u8[:],
) -> bool {
    if cid.len >= 5 && cid[0..5] == "A_AAC" {
        return dec.init_raw_aac(cp).ok();
    }
    if cid == "A_MPEG/L3" || cid == "A_MPEG/L2" {
        return dec.init_raw_mp3(sr, ch_u8).ok();
    }
    if cid == "A_ALAC" {
        let cookie = if cp.len >= 28 { cp[4..28] } else { cp };
        return dec.init_raw_alac(cookie).ok();
    }
    if cid == "A_AC3" {
        return dec.init_raw_ac3(false, sr, ch_u8).ok();
    }
    if cid == "A_EAC3" {
        return dec.init_raw_ac3(true, sr, ch_u8).ok();
    }
    return false;
}

fn alt_init_webm_decoder(
    dec: kometa_codec::AudioDecoder&,
    tr:  const kometa_tv::WebmAudioTrackInfo&,
    src: const u8[:],
) -> bool {
    dec.reset();
    let cid = kometa_tv::ebml_trim_nul(tr.codec_id[0..tr.codec_id_len]);
    let cp = alt_webm_codec_private(tr, src);
    if cid == "A_OPUS" { return alt_init_webm_opus(dec, tr, cp); }
    if cid == "A_VORBIS" { return alt_init_webm_vorbis(dec, cp); }
    if cid == "A_FLAC" {
        let si, ok_si = alt_webm_flac_streaminfo(cp);
        guard ok_si else { return false; }
        return dec.init_raw_flac(si).ok();
    }
    return alt_init_webm_simple(dec, cid, tr.sample_rate, alt_channels_u8(tr.channels), cp);
}

fn alt_init_mp4_decoder(
    dec: kometa_codec::AudioDecoder&,
    tr:  const kometa_tv::Mp4AudioTrackInfo&,
) -> bool {
    dec.reset();
    let ch_u8 = alt_channels_u8(tr.channels);
    let cfg = if tr.cfg_len > 0 && tr.cfg_len <= 64 { tr.cfg_bytes[0..tr.cfg_len] } else { tr.cfg_bytes[0..0] };
    var err = kometa_codec::CodecError.UnsupportedFormat;
    match tr.codec {
        Aac => { err = dec.init_raw_aac(cfg); },
        Opus => { err = dec.init_raw_opus(cfg); },
        Flac => { err = dec.init_raw_flac(cfg); },
        Mp3 => { err = dec.init_raw_mp3(tr.sample_rate, ch_u8); },
        Alac => { err = dec.init_raw_alac(cfg); },
        Ac3 => { err = dec.init_raw_ac3(false, tr.sample_rate, ch_u8); },
        Eac3 => { err = dec.init_raw_ac3(true, tr.sample_rate, ch_u8); },
        Unknown => { return false; },
    }
    return err.ok();
}

fn alt_sync_stream_params(
    alt:    AltAudioTrack&,
    dec:    const kometa_codec::AudioDecoder&,
    def_sr: u32,
    def_ch: u32,
) {
    let si = dec.stream_info;
    alt.sample_rate = if si.sample_rate > 0 { si.sample_rate } else { def_sr };
    alt.channels = if si.channels > 0 { si.channels } else if def_ch > 0 && def_ch <= 255 { def_ch as! u8 } else { 2 };
}

// Opens a specific MKV/WebM audio track into `alt` and initializes `dec`.
fn alt_audio_open_webm(
    alt: AltAudioTrack&,
    dec: kometa_codec::AudioDecoder&,
    src: const u8[:],
    tr:  const kometa_tv::WebmAudioTrackInfo&,
) -> bool {
    alt_audio_close(alt);
    let cur, st = kometa_tv::webm_open_track(src, tr.track_number);
    guard st.ok() else { return false; }
    guard alt_init_webm_decoder(dec, tr, src) else { return false; }
    alt.active = true;
    alt.mode = AltAudioMode.Webm;
    alt.webm_cur = cur;
    alt.webm_track = tr;
    alt_sync_stream_params(alt, dec, tr.sample_rate, tr.channels);
    return alt.sample_rate > 0;
}

// Opens a specific MP4 audio track into `alt` and initializes `dec`.
fn alt_audio_open_mp4(
    alt: AltAudioTrack&,
    dec: kometa_codec::AudioDecoder&,
    src: const u8[:],
    tr:  const kometa_tv::Mp4AudioTrackInfo&,
) -> bool {
    alt_audio_close(alt);
    var ts: u32 = 0;
    guard kometa_tv::mp4_extract_audio_packets(src, tr.track_id, alt.mp4_samples, ts) && alt.mp4_samples.len > 0 else {
        alt.mp4_samples.clear();
        return false;
    }
    guard alt_init_mp4_decoder(dec, tr) else {
        alt.mp4_samples.clear();
        return false;
    }
    alt.active = true;
    alt.mode = AltAudioMode.Mp4;
    alt.mp4_track = tr;
    alt.mp4_ts = ts;
    alt_sync_stream_params(alt, dec, tr.sample_rate, tr.channels);
    return alt.sample_rate > 0;
}

fn alt_webm_cluster_lim(cl_el: kometa_tv::EbmlElement, src_len: i64) -> i64 {
    return if cl_el.unknown_size || cl_el.payload_end > src_len { src_len } else { cl_el.payload_end };
}

fn alt_webm_read_tc_elem(src: const u8[:], el: kometa_tv::EbmlElement, decl_end: i64, scale_ns: u64) -> i64, bool {
    let v, ok = kometa_tv::ebml_read_uint(src, el.payload_start, decl_end);
    guard ok else { return 0, false; }
    return ((v * scale_ns) / 1000) as! i64, true;
}

fn alt_webm_cluster_tc_us(src: const u8[:], cl_el: kometa_tv::EbmlElement, scale_ns: u64) -> i64, bool {
    let lim = alt_webm_cluster_lim(cl_el, src.len);
    var pos = cl_el.payload_start;
    for _ in 8 {
        if pos >= lim { break; }
        let el, decl_end, st = kometa_tv::ebml_peek_header(src, pos, lim, false);
        if !st.ok() { break; }
        if el.id == kometa_tv::ID_CLUSTER_TC {
            let tc_us, ok = alt_webm_read_tc_elem(src, el, decl_end, scale_ns);
            return tc_us, ok;
        }
        if el.unknown_size || decl_end <= pos { break; }
        pos = decl_end;
    }
    return 0, false;
}

fn alt_webm_segment_lim(info: const kometa_tv::WebmInfo&, src_len: i64) -> i64 {
    if !info.segment_unknown && info.segment_end >= 0 && info.segment_end <= src_len {
        return info.segment_end;
    }
    return src_len;
}

fn alt_webm_cluster_after(
    src:       const u8[:],
    el:        kometa_tv::EbmlElement,
    decl_end:  i64,
    scale_ns:  u64,
    target_us: i64,
) -> bool {
    var cl = el;
    cl.payload_end = decl_end;
    let tc_us, ok_tc = alt_webm_cluster_tc_us(src, cl, scale_ns);
    return ok_tc && tc_us > target_us;
}

fn alt_webm_scan_start(info: const kometa_tv::WebmInfo&) -> i64 {
    return if info.first_cluster_offset >= 0 { info.first_cluster_offset } else { info.scan_pos };
}

fn alt_webm_scale_ns(info: const kometa_tv::WebmInfo&) -> u64 {
    return if info.timecode_scale_ns > 0 { info.timecode_scale_ns } else { 1_000_000 };
}

fn alt_webm_find_cluster(cur: const kometa_tv::WebmVideoCursor&, src: const u8[:], target_us: i64) -> i64 {
    var best = alt_webm_scan_start(cur.info);
    var pos = best;
    let lim = alt_webm_segment_lim(cur.info, src.len);
    let scale_ns = alt_webm_scale_ns(cur.info);
    while pos >= 0 && pos < lim {
        let el, decl_end, st = kometa_tv::ebml_peek_header(src, pos, lim, true);
        if !st.ok() { break; }
        if el.id == kometa_tv::ID_CLUSTER {
            if alt_webm_cluster_after(src, el, decl_end, scale_ns, target_us) { break; }
            best = pos;
        }
        if el.unknown_size || decl_end <= pos { break; }
        pos = decl_end;
    }
    return best;
}

fn alt_audio_seek_webm(
    alt:       AltAudioTrack&,
    dec:       kometa_codec::AudioDecoder&,
    src:       const u8[:],
    target_us: i64,
) -> bool {
    guard alt_init_webm_decoder(dec, alt.webm_track, src) else { return false; }
    let best_pos = alt_webm_find_cluster(alt.webm_cur, src, target_us);
    alt.webm_cur.cluster_pos = best_pos;
    alt.webm_cur.cluster_end = -1;
    alt.webm_cur.cluster_unknown = false;
    alt.webm_cur.elem_pos = -1;
    alt.webm_cur.in_cluster = false;
    alt.webm_cur.saw_cluster = false;
    alt.webm_cur.lace_active = false;
    alt.eos = false;
    var scratch: f32[>..] = [];
    scratch.resize(kometa_codec::AUDIO_DECODE_CHUNK_MIN_F32, 0.0);
    for _ in 256 {
        let pkt, st = kometa_tv::next(alt.webm_cur, src);
        if st == kometa_tv::DemuxStatus.End {
            alt.eos = true;
            break;
        }
        guard st.ok() else { return false; }
        let _ = dec.decode_raw_packet(kometa_tv::slice(pkt, src), scratch[..]);
        if pkt.pts_us >= target_us { break; }
    }
    return true;
}

fn alt_mp4_bsearch_pos(samples: const kometa_tv::VideoPacket[:], target_us: i64) -> i64 {
    var lo: i64 = 0;
    var hi: i64 = samples.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        if samples[mid].pts_us <= target_us {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    let idx = if lo > 0 { lo - 1 } else { 0 };
    return if idx >= 2 { idx - 2 } else { 0 };
}

fn alt_audio_seek_mp4(
    alt:       AltAudioTrack&,
    dec:       kometa_codec::AudioDecoder&,
    src:       const u8[:],
    target_us: i64,
) -> bool {
    guard alt_init_mp4_decoder(dec, alt.mp4_track) else { return false; }
    alt.eos = false;
    let n = alt.mp4_samples.len;
    if n == 0 {
        alt.eos = true;
        return true;
    }
    let start_pos = alt_mp4_bsearch_pos(alt.mp4_samples[..], target_us);
    alt.mp4_pos = start_pos;
    var scratch: f32[>..] = [];
    scratch.resize(kometa_codec::AUDIO_DECODE_CHUNK_MIN_F32, 0.0);
    for _ in 8 {
        if alt.mp4_pos >= n {
            alt.eos = true;
            break;
        }
        let pkt = alt.mp4_samples[alt.mp4_pos];
        if pkt.pts_us >= target_us { break; }
        alt.mp4_pos += 1;
        let _ = dec.decode_raw_packet(kometa_tv::slice(pkt, src), scratch[..]);
    }
    return true;
}

// Seeks the active alternate audio track to `target_us` and re-primes `dec`.
fn alt_audio_seek_us(
    alt:       AltAudioTrack&,
    dec:       kometa_codec::AudioDecoder&,
    src:       const u8[:],
    target_us: i64,
) -> bool {
    guard alt.active else { return false; }
    let tgt = if target_us > 0 { target_us } else { 0 };
    if alt.mode == AltAudioMode.Webm { return alt_audio_seek_webm(alt, dec, src, tgt); }
    if alt.mode == AltAudioMode.Mp4 { return alt_audio_seek_mp4(alt, dec, src, tgt); }
    return false;
}

fn alt_audio_next_pkt(alt: AltAudioTrack&, src: const u8[:]) -> kometa_tv::VideoPacket, bool, bool {
    if alt.mode == AltAudioMode.Webm {
        let pkt, st = kometa_tv::next(alt.webm_cur, src);
        if st == kometa_tv::DemuxStatus.End { return pkt, false, true; }
        if !st.ok() { return pkt, false, false; }
        return pkt, true, false;
    }
    if alt.mp4_pos >= alt.mp4_samples.len {
        return kometa_tv::VideoPacket { .. }, false, true;
    }
    let pkt = alt.mp4_samples[alt.mp4_pos];
    alt.mp4_pos += 1;
    return pkt, true, false;
}

// Decodes one PCM audio frame from `alt` into `out_pcm`, returning `(frames_written, status)`.
fn alt_audio_step(
    alt:     AltAudioTrack&,
    dec:     kometa_codec::AudioDecoder&,
    src:     const u8[:],
    out_pcm: f32[:],
) -> i64, AltAudioStatus {
    guard alt.active else { return 0, AltAudioStatus.Error; }
    if alt.eos { return 0, AltAudioStatus.Eos; }
    for _ in 8 {
        let pkt, ok_p, is_eos = alt_audio_next_pkt(alt, src);
        if is_eos {
            alt.eos = true;
            return 0, AltAudioStatus.Eos;
        }
        guard ok_p else { return 0, AltAudioStatus.Error; }
        let res = dec.decode_raw_packet(kometa_tv::slice(pkt, src), out_pcm);
        if res.err.ok() && res.frames_written > 0 {
            return res.frames_written, AltAudioStatus.PcmFrame;
        }
    }
    return 0, AltAudioStatus.Ok;
}
