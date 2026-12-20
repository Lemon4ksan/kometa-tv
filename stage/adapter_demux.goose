// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Zero-copy packet normalizers over media/mp4.goose and media/webm.goose cursors.
namespace kometa_stage;

const STAGE_MAX_U32_I64: i64 = 4_294_967_295;

fn map_video_codec(c: kometa_tv::VideoCodec) -> CodecTag {
    match c {
        H264 => { return CodecTag.H264; },
        Vp8 => { return CodecTag.Vp8; },
        Vp9 => { return CodecTag.Vp9; },
        Av1 => { return CodecTag.Av1; },
        _ => { return CodecTag.Unknown; },
    }
}

fn map_demux_status(st: kometa_tv::DemuxStatus) -> DemuxStatusTag {
    match st {
        Ok => { return DemuxStatusTag.Ok; },
        End => { return DemuxStatusTag.End; },
        NeedMoreInput => { return DemuxStatusTag.NeedMoreInput; },
        InvalidHeader => { return DemuxStatusTag.InvalidHeader; },
        Corrupted => { return DemuxStatusTag.Corrupted; },
    }
}

fn map_container_tag(c: kometa_tv::VideoStreamContainer) -> ContainerTag {
    match c {
        Mp4 => { return ContainerTag.Mp4; },
        Webm => { return ContainerTag.Webm; },
        Ivf => { return ContainerTag.Ivf; },
        AnnexBH264 => { return ContainerTag.AnnexBH264; },
        Auto => { return ContainerTag.Unknown; },
    }
}

// Single AVCC NAL-length normalizer matching av_mse.goose:220 and pipeline.goose:233.
fn normalize_nal_len(codec: kometa_tv::VideoCodec, extra: const u8[:]) -> i32 {
    guard codec == kometa_tv::VideoCodec.H264 && extra.len >= 7 && extra[0] == 1 else {
        return 4;
    }
    let len_m1: i32 = extra[4] & 3;
    return len_m1 + 1;
}

fn can_continue_mp4(cur: const kometa_tv::Mp4VideoCursor&, at_eos: bool) -> bool {
    return !at_eos && cur.is_fragmented;
}

fn can_continue_mp4_audio(cur: const kometa_tv::Mp4AudioCursor&, at_eos: bool) -> bool {
    return !at_eos && cur.is_fragmented;
}

fn can_continue_webm(cur: const kometa_tv::WebmVideoCursor&, at_eos: bool) -> bool {
    return !at_eos && cur.info.segment_unknown;
}

fn webm_cluster_ended(cur: const kometa_tv::WebmVideoCursor&, buf_len: i64, at_eos: bool) -> bool {
    return at_eos && cur.in_cluster && cur.cluster_unknown && cur.elem_pos >= buf_len;
}

fn packet_needs_webm_unpack(cur: const kometa_tv::WebmVideoCursor&) -> bool {
    return kometa_tv::webm_needs_unpack(cur.info);
}

// Converts a `kometa_tv::VideoPacket` into a bounded `PacketSpan` without copying payload bytes.
fn packet_from_video_pkt(
    pkt:       const kometa_tv::VideoPacket&,
    track:     TrackRole,
    container: ContainerTag,
    codec:     CodecTag,
    epoch:     u32,
) -> PacketSpan, bool {
    guard pkt.data_off >= 0 && pkt.data_len >= 0 else {
        return PacketSpan { .. }, false;
    }
    guard pkt.data_off <= STAGE_MAX_U32_I64 && pkt.data_len <= STAGE_MAX_U32_I64 else {
        return PacketSpan { .. }, false;
    }
    var flags: u8 = 0;
    if pkt.keyframe {
        flags |= PKT_FLAG_KEYFRAME;
    }
    return PacketSpan {
        track:     track,
        container: container,
        codec:     codec,
        off:       pkt.data_off as! u32,
        len:       pkt.data_len as! u32,
        pts_us:    pkt.pts_us,
        dts_us:    pkt.dts_us,
        dur_us:    pkt.duration_us,
        epoch:     epoch,
        flags:     flags,
    }, true;
}

fn pull_mp4_video_span(
    cur:    kometa_tv::Mp4VideoCursor&,
    src:    const u8[:],
    at_eos: bool,
    epoch:  u32,
) -> PacketSpan, DemuxStatusTag {
    let pkt, pst = cur.next(src);
    if pst == kometa_tv::DemuxStatus.End && can_continue_mp4(cur, at_eos) {
        return PacketSpan { .. }, DemuxStatusTag.NeedMoreInput;
    }
    let tag = map_demux_status(pst);
    guard tag == DemuxStatusTag.Ok else {
        return PacketSpan { .. }, tag;
    }
    let span, ok = packet_from_video_pkt(
        pkt, TrackRole.Video, ContainerTag.Mp4, map_video_codec(cur.info.codec), epoch,
    );
    if !ok {
        return PacketSpan { .. }, DemuxStatusTag.Corrupted;
    }
    return span, DemuxStatusTag.Ok;
}

fn pull_webm_video_span(
    cur:    kometa_tv::WebmVideoCursor&,
    src:    const u8[:],
    at_eos: bool,
    epoch:  u32,
) -> PacketSpan, DemuxStatusTag {
    let pkt, pst = cur.next(src);
    if pst == kometa_tv::DemuxStatus.NeedMoreInput && webm_cluster_ended(cur, src.len, at_eos) {
        return PacketSpan { .. }, DemuxStatusTag.End;
    }
    if pst == kometa_tv::DemuxStatus.End && can_continue_webm(cur, at_eos) {
        return PacketSpan { .. }, DemuxStatusTag.NeedMoreInput;
    }
    let tag = map_demux_status(pst);
    guard tag == DemuxStatusTag.Ok else {
        return PacketSpan { .. }, tag;
    }
    let span, ok = packet_from_video_pkt(
        pkt, TrackRole.Video, ContainerTag.Webm, map_video_codec(cur.info.video.codec), epoch,
    );
    if !ok {
        return PacketSpan { .. }, DemuxStatusTag.Corrupted;
    }
    return span, DemuxStatusTag.Ok;
}

fn pull_mp4_audio_span(
    cur:    kometa_tv::Mp4AudioCursor&,
    src:    const u8[:],
    at_eos: bool,
    epoch:  u32,
) -> PacketSpan, DemuxStatusTag {
    let pkt, pst = kometa_tv::mp4_audio_next(cur, src);
    if pst == kometa_tv::DemuxStatus.End && can_continue_mp4_audio(cur, at_eos) {
        return PacketSpan { .. }, DemuxStatusTag.NeedMoreInput;
    }
    let tag = map_demux_status(pst);
    guard tag == DemuxStatusTag.Ok else {
        return PacketSpan { .. }, tag;
    }
    let span, ok = packet_from_video_pkt(
        pkt, TrackRole.Audio, ContainerTag.Mp4, CodecTag.Aac, epoch,
    );
    if !ok {
        return PacketSpan { .. }, DemuxStatusTag.Corrupted;
    }
    return span, DemuxStatusTag.Ok;
}
