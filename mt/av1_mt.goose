// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in multi-threaded AV1 tile decoder using Goose thread_fn workers and flat qput/qget queues.
namespace kometa_av1_mt;

import std;
import kometa_video from "..";

struct Av1MtRefMeta {
    slot_idx: i32  = -1,
    is_16:    bool = false,
    w:        i64  = 0,
    h:        i64  = 0,
    cw:       i64  = 0,
    ch:       i64  = 0,
    y_off:    i64  = 0,
    uv_off:   i64  = 0,
}

root struct Av1MtFramePack {
    ref_meta:    Av1MtRefMeta[>..]                 = [],
    ref_y8:      u8[>..]                           = [],
    ref_u8:      u8[>..]                           = [],
    ref_v8:      u8[>..]                           = [],
    ref_y16:     u16[>..]                          = [],
    ref_u16:     u16[>..]                          = [],
    ref_v16:     u16[>..]                          = [],
    rp_slot_idx: i32[>..]                          = [],
    rp_blocks:   kometa_video::Av1TempMvBlock[>..] = [],
}

struct Av1MtTileJob {
    quit:                 bool                           = false,
    seq_gen:              i64                            = 0,
    tidx:                 i64                            = 0,
    dec:                  kometa_video::Av1Decoder       = kometa_video::Av1Decoder {},
    ts:                   kometa_video::Av1TileState     = kometa_video::Av1TileState {},
    tile_bytes:           u8[]                           = [],
    cur_slot:             i64                            = 0,
    sr_slot:              i64                            = 0,
    y_stride:             i64                            = 0,
    uv_stride:            i64                            = 0,
    slot_cap_y:           i64                            = 0,
    slot_cap_uv:          i64                            = 0,
    restore_planes:       i32                            = 0,
    lf_sharpness:         i32                            = -1,
    lf_lut:               kometa_video::Av1FilterLUT     = kometa_video::Av1FilterLUT {},
    lflvl_frame:          u8[512]                        = [0; 512],
    dq_frame:             u16[48]                        = [0; 48],
    jnt_weights:          i32[64]                        = [0; 64],
    gmv_warp_allow:       bool[7]                        = [false; 7],
    ref_scale_x:          i32[7]                         = [0; 7],
    ref_step_x:           i32[7]                         = [0; 7],
    ref_scale_y:          i32[7]                         = [0; 7],
    ref_step_y:           i32[7]                         = [0; 7],
    ref_poc:              i32[7]                         = [0; 7],
    ref_slot:             i32[7]                         = [-1; 7],
    in_cdf:               kometa_video::Av1CdfContext    = kometa_video::Av1CdfContext {},
    prev_seg:             u8[]                           = [],
    cur_seg:              u8[]                           = [],
    rf_use_ref_frame_mvs: bool                           = false,
    rf_hp:                bool                           = false,
    rf_force_int:         bool                           = false,
    rf_sign_bias:         u8[7]                          = [0; 7],
    rf_mfmv_sign:         u8[7]                          = [0; 7],
    rf_pocdiff:           i8[7]                          = [0; 7],
    rf_mfmv_ref:          u8[3]                          = [0; 3],
    rf_mfmv_ref2cur:      i8[3]                          = [0; 3],
    rf_mfmv_ref2ref:      u8[21]                         = [0; 21],
    rf_n_mfmvs:           i32                            = 0,
    rf_cur_rp_slot:       i32                            = 0,
    rf_ref_rp_slot:       i32[7]                         = [-1; 7],
    rf_rp_stride:         i64                            = 0,
    rf_rp_frame_len:      i64                            = 0,
    ref_meta:             Av1MtRefMeta[]                 = [],
    ref_y8:               u8[]                           = [],
    ref_u8:               u8[]                           = [],
    ref_v8:               u8[]                           = [],
    ref_y16:              u16[]                          = [],
    ref_u16:              u16[]                          = [],
    ref_v16:              u16[]                          = [],
    rp_slots:             i32[]                          = [],
    rp_blocks:            kometa_video::Av1TempMvBlock[] = [],
}

struct Av1MtLfEntry {
    sb_idx: i64                     = 0,
    f:      kometa_video::Av1Filter = kometa_video::Av1Filter {},
}

struct Av1MtLrEntry {
    sb_idx: i64                          = 0,
    r:      kometa_video::Av1Restoration = kometa_video::Av1Restoration {},
}

struct Av1MtTileResult {
    seq_gen:   i64                            = 0,
    tidx:      i64                            = 0,
    ok:        bool                           = false,
    ts:        kometa_video::Av1TileState     = kometa_video::Av1TileState {},
    bd:        i32                            = 8,
    px0:       i64                            = 0,
    py0:       i64                            = 0,
    pw:        i64                            = 0,
    ph:        i64                            = 0,
    cpx0:      i64                            = 0,
    cpy0:      i64                            = 0,
    cpw:       i64                            = 0,
    cph:       i64                            = 0,
    y8:        u8[]                           = [],
    u8_:       u8[]                           = [],
    v8:        u8[]                           = [],
    y16:       u16[]                          = [],
    u16_:      u16[]                          = [],
    v16:       u16[]                          = [],
    mi_x0:     i32                            = 0,
    mi_y0:     i32                            = 0,
    mi_w:      i32                            = 0,
    mi_h:      i32                            = 0,
    seg_mi:    u8[]                           = [],
    lf_lvl:    u8[]                           = [],
    lf_lvl_uv: u8[]                           = [],
    actx_tx_y: u8[]                           = [],
    actx_tx_u: u8[]                           = [],
    tx_re_y:   u8[]                           = [],
    tx_re_uv:  u8[]                           = [],
    lf_sb:     Av1MtLfEntry[]                 = [],
    lr_sb:     Av1MtLrEntry[]                 = [],
    save_tmv:  bool                           = false,
    tmv_rp:    kometa_video::Av1TempMvBlock[] = [],
}

// Persistent worker-thread pool for multi-tile AV1 frame decoding.
root struct Av1MtPool {
    workers:     i64[>..] = [],
    num_workers: i64      = 0,
    seq_gen:     i64      = 0,
}

fn mt_copy_u8_arr(src: const u8[:]) -> u8[] {
    let out: u8[] = src;
    return out;
}

fn mt_copy_u16_arr(src: const u16[:]) -> u16[] {
    let out: u16[] = src;
    return out;
}

fn mt_copy_i32_arr(src: const i32[:]) -> i32[] {
    let out: i32[] = src;
    return out;
}

fn mt_copy_ref_meta(src: const Av1MtRefMeta[:]) -> Av1MtRefMeta[] {
    let out: Av1MtRefMeta[] = src;
    return out;
}

fn mt_copy_tmv_arr(src: const kometa_video::Av1TempMvBlock[:]) -> kometa_video::Av1TempMvBlock[] {
    let out: kometa_video::Av1TempMvBlock[] = src;
    return out;
}

fn mt_pack_u8_rect(src: const u8[:], base: i64, stride: i64, x0: i64, y0: i64, w: i64, h: i64) -> u8[] {
    if w <= 0 || h <= 0 { return []; }
    var out: u8[>..] = [];
    out.resize(w * h, 0);
    guard base >= 0 && stride >= x0 + w && base + (y0 + h - 1) * stride + x0 + w <= src.len else {
        return copy(out);
    }
    for r in 0..h {
        let srow = base + (y0 + r) * stride + x0;
        let drow = r * w;
        out[drow..drow + w].move_from(src[srow..srow + w]);
    }
    return copy(out);
}

fn mt_pack_u16_rect(src: const u16[:], base: i64, stride: i64, x0: i64, y0: i64, w: i64, h: i64) -> u16[] {
    if w <= 0 || h <= 0 { return []; }
    var out: u16[>..] = [];
    out.resize(w * h, 0);
    guard base >= 0 && stride >= x0 + w && base + (y0 + h - 1) * stride + x0 + w <= src.len else {
        return copy(out);
    }
    for r in 0..h {
        let srow = base + (y0 + r) * stride + x0;
        let drow = r * w;
        out[drow..drow + w].move_from(src[srow..srow + w]);
    }
    return copy(out);
}

fn mt_unpack_u8_rect(dst: u8[:], base: i64, stride: i64, x0: i64, y0: i64, w: i64, h: i64, src: const u8[:], src_off: i64) {
    guard w > 0 && h > 0 && src_off >= 0 && src_off + w * h <= src.len else { return; }
    guard base >= 0 && stride >= x0 + w && base + (y0 + h - 1) * stride + x0 + w <= dst.len else { return; }
    for r in 0..h {
        let drow = base + (y0 + r) * stride + x0;
        let srow = src_off + r * w;
        dst[drow..drow + w].move_from(src[srow..srow + w]);
    }
}

fn mt_unpack_u16_rect(dst: u16[:], base: i64, stride: i64, x0: i64, y0: i64, w: i64, h: i64, src: const u16[:], src_off: i64) {
    guard w > 0 && h > 0 && src_off >= 0 && src_off + w * h <= src.len else { return; }
    guard base >= 0 && stride >= x0 + w && base + (y0 + h - 1) * stride + x0 + w <= dst.len else { return; }
    for r in 0..h {
        let drow = base + (y0 + r) * stride + x0;
        let srow = src_off + r * w;
        dst[drow..drow + w].move_from(src[srow..srow + w]);
    }
}

fn mt_pack_lf_pair(src: const u8[:], b4_stride: i64, x0: i64, y0: i64, w: i64, h: i64, slot: i64) -> u8[] {
    if w <= 0 || h <= 0 { return []; }
    var out: u8[>..] = [];
    out.resize(w * h * 2, 0);
    guard x0 >= 0 && y0 >= 0 && slot >= 0 && slot <= 2 && x0 + w <= b4_stride && ((y0 + h - 1) * b4_stride + x0 + w) * 4 <= src.len else {
        return copy(out);
    }
    for r in 0..h {
        let srow = (y0 + r) * b4_stride + x0;
        let drow = r * w * 2;
        for c in 0..w {
            let si = (srow + c) * 4 + slot;
            out[drow + c * 2] = src[si];
            out[drow + c * 2 + 1] = src[si + 1];
        }
    }
    return copy(out);
}

fn mt_unpack_lf_pair(dst: u8[:], b4_stride: i64, x0: i64, y0: i64, w: i64, h: i64, slot: i64, src: const u8[:]) {
    guard w > 0 && h > 0 && w * h * 2 <= src.len else { return; }
    guard x0 >= 0 && y0 >= 0 && slot >= 0 && slot <= 2 && x0 + w <= b4_stride && ((y0 + h - 1) * b4_stride + x0 + w) * 4 <= dst.len else { return; }
    for r in 0..h {
        let drow = (y0 + r) * b4_stride + x0;
        let srow = r * w * 2;
        for c in 0..w {
            let di = (drow + c) * 4 + slot;
            dst[di] = src[srow + c * 2];
            dst[di + 1] = src[srow + c * 2 + 1];
        }
    }
}

fn mt_append_u8_rect(out: u8[>..]&, src: const u8[:], base: i64, stride: i64, w: i64, h: i64) -> i64 {
    let off = out.len;
    guard w > 0 && h > 0 else { return off; }
    out.resize(off + w * h, 0);
    guard base >= 0 && stride >= w && base + (h - 1) * stride + w <= src.len else { return off; }
    for r in 0..h {
        let srow = base + r * stride;
        let drow = off + r * w;
        out[drow..drow + w].move_from(src[srow..srow + w]);
    }
    return off;
}

fn mt_append_u16_rect(out: u16[>..]&, src: const u16[:], base: i64, stride: i64, w: i64, h: i64) -> i64 {
    let off = out.len;
    guard w > 0 && h > 0 else { return off; }
    out.resize(off + w * h, 0);
    guard base >= 0 && stride >= w && base + (h - 1) * stride + w <= src.len else { return off; }
    for r in 0..h {
        let srow = base + r * stride;
        let drow = off + r * w;
        out[drow..drow + w].move_from(src[srow..srow + w]);
    }
    return off;
}

fn mt_pack_ref_8(w: const kometa_video::Av1TileWork&, s: i64, rw: i64, rh: i64, cw: i64, ch: i64, pack: Av1MtFramePack&) {
    let sy = s * w.slot_cap_y;
    let suv = s * w.slot_cap_uv;
    let y_off = mt_append_u8_rect(pack.ref_y8, w.pool_y[..], sy, w.y_stride, rw, rh);
    let u_off = mt_append_u8_rect(pack.ref_u8, w.pool_u[..], suv, w.uv_stride, cw, ch);
    let _ = mt_append_u8_rect(pack.ref_v8, w.pool_v[..], suv, w.uv_stride, cw, ch);
    pack.ref_meta.push(Av1MtRefMeta { slot_idx: s as! i32, is_16: false, w: rw, h: rh, cw: cw, ch: ch, y_off: y_off, uv_off: u_off });
}

fn mt_pack_ref_16(w: const kometa_video::Av1TileWork&, s: i64, rw: i64, rh: i64, cw: i64, ch: i64, pack: Av1MtFramePack&) {
    let sy = s * w.slot_cap_y;
    let suv = s * w.slot_cap_uv;
    let y_off = mt_append_u16_rect(pack.ref_y16, w.pool_y16[..], sy, w.y_stride, rw, rh);
    let u_off = mt_append_u16_rect(pack.ref_u16, w.pool_u16[..], suv, w.uv_stride, cw, ch);
    let _ = mt_append_u16_rect(pack.ref_v16, w.pool_v16[..], suv, w.uv_stride, cw, ch);
    pack.ref_meta.push(Av1MtRefMeta { slot_idx: s as! i32, is_16: true, w: rw, h: rh, cw: cw, ch: ch, y_off: y_off, uv_off: u_off });
}

fn mt_pack_ref_slot(dec: const kometa_video::Av1Decoder&, w: const kometa_video::Av1TileWork&, slot: i32, pack: Av1MtFramePack&) {
    let s: i64 = slot;
    guard s >= 0 && s < kometa_video::AV1_POOL_SLOTS else { return; }
    let meta = dec.pool_refs[s];
    let rw: i64 = meta.width;
    let rh: i64 = meta.height;
    var cw: i64 = 0;
    var ch: i64 = 0;
    if !dec.slot_mono[s] {
        cw = (meta.width + dec.slot_ss_hor[s]) >> (dec.slot_ss_hor[s] as! u32);
        ch = (meta.height + dec.slot_ss_ver[s]) >> (dec.slot_ss_ver[s] as! u32);
    }
    if dec.slot_bit_depth[s] > 8 {
        mt_pack_ref_16(w, s, rw, rh, cw, ch, pack);
    } else {
        mt_pack_ref_8(w, s, rw, rh, cw, ch, pack);
    }
}

fn mt_pack_frame_refs(dec: const kometa_video::Av1Decoder&, w: const kometa_video::Av1TileWork&, pack: Av1MtFramePack&) {
    let ftype = dec.hdr.frame_type;
    if ftype != kometa_video::AV1_FRAME_INTER && ftype != kometa_video::AV1_FRAME_SWITCH { return; }
    var seen: bool[10] = [false; 10];
    for i in 7 {
        let s = w.ref_slot[i];
        if s >= 0 && s < 10 && !seen[s] {
            seen[s] = true;
            mt_pack_ref_slot(dec, w, s, pack);
        }
    }
}

fn mt_append_rp_slot(rf: const kometa_video::Av1RefMvFrame&, s: i32, pack: Av1MtFramePack&) {
    let base: i64 = s * rf.rp_frame_len;
    guard base >= 0 && base + rf.rp_frame_len <= rf.rp_pool.len else { return; }
    pack.rp_slot_idx.push(s);
    let dbase = pack.rp_blocks.len;
    pack.rp_blocks.resize(dbase + rf.rp_frame_len, kometa_video::Av1TempMvBlock { mv: kometa_video::av1_mv_zero(), ref_idx: 0 });
    for k in 0..rf.rp_frame_len { pack.rp_blocks[dbase + k] = rf.rp_pool[base + k]; }
}

fn mt_pack_frame_rps(rf: const kometa_video::Av1RefMvFrame&, pack: Av1MtFramePack&) {
    if !rf.use_ref_frame_mvs || rf.rp_frame_len <= 0 { return; }
    var seen: bool[9] = [false; 9];
    for n in 0..rf.n_mfmvs {
        let ri = rf.mfmv_ref[n] as! i64;
        if ri < 0 || ri >= 7 { continue; }
        let s = rf.ref_rp_slot[ri];
        if s < 0 || s >= 9 || seen[s] { continue; }
        seen[s] = true;
        mt_append_rp_slot(rf, s, pack);
    }
}

fn mt_init_job_rf(job: Av1MtTileJob&, rf: const kometa_video::Av1RefMvFrame&) {
    job.rf_use_ref_frame_mvs = rf.use_ref_frame_mvs;
    job.rf_hp = rf.hp;
    job.rf_force_int = rf.force_integer_mv;
    job.rf_sign_bias = rf.sign_bias;
    job.rf_mfmv_sign = rf.mfmv_sign;
    job.rf_pocdiff = rf.pocdiff;
    job.rf_mfmv_ref = rf.mfmv_ref;
    job.rf_mfmv_ref2cur = rf.mfmv_ref2cur;
    job.rf_mfmv_ref2ref = rf.mfmv_ref2ref;
    job.rf_n_mfmvs = rf.n_mfmvs;
    job.rf_cur_rp_slot = rf.cur_rp_slot;
    job.rf_ref_rp_slot = rf.ref_rp_slot;
    job.rf_rp_stride = rf.rp_stride;
    job.rf_rp_frame_len = rf.rp_frame_len;
}

fn mt_make_tile_job(
    dec:     const kometa_video::Av1Decoder&,
    w:       const kometa_video::Av1TileWork&,
    rf:      const kometa_video::Av1RefMvFrame&,
    pack:    const Av1MtFramePack&,
    pkt:     const u8[:],
    tidx:    i64,
    seq_gen: i64,
) -> Av1MtTileJob {
    var ts = w.ts[tidx];
    let tile_len = ts.data_end - ts.data_start;
    let no_u8: u8[] = [];
    ts.data_start = 0;
    ts.data_end = tile_len;
    var job = Av1MtTileJob {
        quit:         false, seq_gen: seq_gen, tidx: tidx, dec: dec, ts: ts,
        tile_bytes:   mt_copy_u8_arr(pkt[(w.ts[tidx].data_start)..(w.ts[tidx].data_end)]),
        cur_slot:     w.cur_slot, sr_slot: w.sr_slot, y_stride: w.y_stride, uv_stride: w.uv_stride,
        slot_cap_y:   w.slot_cap_y, slot_cap_uv: w.slot_cap_uv, restore_planes: w.restore_planes,
        lf_sharpness: w.lf_sharpness, lf_lut: w.lf_lut, lflvl_frame: w.lflvl_frame,
        dq_frame:     w.dq_frame, jnt_weights: w.jnt_weights, gmv_warp_allow: w.gmv_warp_allow,
        ref_scale_x:  w.ref_scale_x, ref_step_x: w.ref_step_x,
        ref_scale_y:  w.ref_scale_y, ref_step_y: w.ref_step_y,
        ref_poc:      w.ref_poc, ref_slot: w.ref_slot, in_cdf: w.in_cdf,
        prev_seg:     if w.prev_seg.len > 0 { mt_copy_u8_arr(w.prev_seg[..]) } else { copy(no_u8) },
        cur_seg:      if w.cur_seg.len > 0 { mt_copy_u8_arr(w.cur_seg[..]) } else { copy(no_u8) },
        ref_meta:     mt_copy_ref_meta(pack.ref_meta[..]),
        ref_y8:       mt_copy_u8_arr(pack.ref_y8[..]),
        ref_u8:       mt_copy_u8_arr(pack.ref_u8[..]),
        ref_v8:       mt_copy_u8_arr(pack.ref_v8[..]),
        ref_y16:      mt_copy_u16_arr(pack.ref_y16[..]),
        ref_u16:      mt_copy_u16_arr(pack.ref_u16[..]),
        ref_v16:      mt_copy_u16_arr(pack.ref_v16[..]),
        rp_slots:     mt_copy_i32_arr(pack.rp_slot_idx[..]),
        rp_blocks:    mt_copy_tmv_arr(pack.rp_blocks[..]),
    };
    mt_init_job_rf(job, rf);
    return job;
}

fn mt_worker_ensure_pools(lw: kometa_video::Av1TileWork&, job: const Av1MtTileJob&) {
    lw.y_stride = job.y_stride;
    lw.uv_stride = job.uv_stride;
    lw.slot_cap_y = job.slot_cap_y;
    lw.slot_cap_uv = job.slot_cap_uv;
    lw.cur_slot = job.cur_slot;
    lw.sr_slot = job.sr_slot;
    let total_y = kometa_video::AV1_POOL_SLOTS * job.slot_cap_y;
    let total_uv = kometa_video::AV1_POOL_SLOTS * job.slot_cap_uv;
    if job.dec.seq.bit_depth > 8 {
        if lw.pool_y16.len < total_y { lw.pool_y16.resize(total_y, 0); }
        if total_uv > 0 && lw.pool_u16.len < total_uv {
            lw.pool_u16.resize(total_uv, 0);
            lw.pool_v16.resize(total_uv, 0);
        }
        return;
    }
    if lw.pool_y.len < total_y { lw.pool_y.resize(total_y, 0); }
    if total_uv > 0 && lw.pool_u.len < total_uv {
        lw.pool_u.resize(total_uv, 0);
        lw.pool_v.resize(total_uv, 0);
    }
}

fn mt_worker_copy_one_ref(lw: kometa_video::Av1TileWork&, m: const Av1MtRefMeta&, job: const Av1MtTileJob&) {
    let s: i64 = m.slot_idx;
    guard s >= 0 && s < kometa_video::AV1_POOL_SLOTS else { return; }
    let sy = s * lw.slot_cap_y;
    let suv = s * lw.slot_cap_uv;
    if m.is_16 {
        mt_unpack_u16_rect(lw.pool_y16[..], sy, lw.y_stride, 0, 0, m.w, m.h, job.ref_y16, m.y_off);
        if m.cw > 0 && m.ch > 0 {
            mt_unpack_u16_rect(lw.pool_u16[..], suv, lw.uv_stride, 0, 0, m.cw, m.ch, job.ref_u16, m.uv_off);
            mt_unpack_u16_rect(lw.pool_v16[..], suv, lw.uv_stride, 0, 0, m.cw, m.ch, job.ref_v16, m.uv_off);
        }
        return;
    }
    mt_unpack_u8_rect(lw.pool_y[..], sy, lw.y_stride, 0, 0, m.w, m.h, job.ref_y8, m.y_off);
    if m.cw > 0 && m.ch > 0 {
        mt_unpack_u8_rect(lw.pool_u[..], suv, lw.uv_stride, 0, 0, m.cw, m.ch, job.ref_u8, m.uv_off);
        mt_unpack_u8_rect(lw.pool_v[..], suv, lw.uv_stride, 0, 0, m.cw, m.ch, job.ref_v8, m.uv_off);
    }
}

fn mt_worker_copy_refs(lw: kometa_video::Av1TileWork&, job: const Av1MtTileJob&) {
    for i in 0..job.ref_meta.len {
        let m .= job.ref_meta[i];
        mt_worker_copy_one_ref(lw, m, job);
    }
}

fn mt_zero_u8(buf: u8[:], start: i64, cnt: i64) {
    guard start >= 0 && cnt > 0 && start + cnt <= buf.len else { return; }
    for k in start..(start + cnt) { buf[k] = 0; }
}

fn mt_zero_u16(buf: u16[:], start: i64, cnt: i64) {
    guard start >= 0 && cnt > 0 && start + cnt <= buf.len else { return; }
    for k in start..(start + cnt) { buf[k] = 0; }
}

fn mt_worker_clear_cur(lw: kometa_video::Av1TileWork&) {
    let sy = lw.cur_slot * lw.slot_cap_y;
    let suv = lw.cur_slot * lw.slot_cap_uv;
    if lw.bd > 8 {
        mt_zero_u16(lw.pool_y16[..], sy, lw.slot_cap_y);
        if lw.has_chroma {
            mt_zero_u16(lw.pool_u16[..], suv, lw.slot_cap_uv);
            mt_zero_u16(lw.pool_v16[..], suv, lw.slot_cap_uv);
        }
        return;
    }
    mt_zero_u8(lw.pool_y[..], sy, lw.slot_cap_y);
    if lw.has_chroma {
        mt_zero_u8(lw.pool_u[..], suv, lw.slot_cap_uv);
        mt_zero_u8(lw.pool_v[..], suv, lw.slot_cap_uv);
    }
}

fn mt_worker_setup_rf(lrf: kometa_video::Av1RefMvFrame&, job: const Av1MtTileJob&) {
    let hdr = job.dec.hdr;
    let seq = job.dec.seq;
    let rp_stride = job.rf_rp_stride;
    lrf.sbsz = if seq.sb128 { 32 } else { 16 };
    lrf.use_ref_frame_mvs = job.rf_use_ref_frame_mvs;
    lrf.hp = job.rf_hp;
    lrf.force_integer_mv = job.rf_force_int;
    lrf.iw8 = (hdr.width[0] + 7) >> 3;
    lrf.ih8 = (hdr.height + 7) >> 3;
    lrf.iw4 = lrf.iw8 << 1;
    lrf.ih4 = lrf.ih8 << 1;
    lrf.rp_stride = rp_stride;
    lrf.r_stride = rp_stride * 2;
    lrf.sign_bias = job.rf_sign_bias;
    lrf.mfmv_sign = job.rf_mfmv_sign;
    lrf.pocdiff = job.rf_pocdiff;
    lrf.mfmv_ref = job.rf_mfmv_ref;
    lrf.mfmv_ref2cur = job.rf_mfmv_ref2cur;
    lrf.mfmv_ref2ref = job.rf_mfmv_ref2ref;
    lrf.n_mfmvs = job.rf_n_mfmvs;
    lrf.cur_rp_slot = job.rf_cur_rp_slot;
    lrf.ref_rp_slot = job.rf_ref_rp_slot;
    lrf.rp_frame_len = job.rf_rp_frame_len;
    let need_r = 35 * lrf.r_stride;
    if lrf.r.len < need_r {
        lrf.r.resize(need_r, kometa_video::Av1RefMvBlock { mv0: kometa_video::av1_mv_zero(), mv1: kometa_video::av1_mv_zero(), ref0: 0, ref1: -1, bs: 0, mf: 0 });
    }
    let need_proj = 16 * rp_stride;
    if lrf.rp_proj.len < need_proj {
        lrf.rp_proj.resize(need_proj, kometa_video::Av1TempMvBlock { mv: kometa_video::av1_mv_invalid(), ref_idx: 0 });
    }
    if job.rf_rp_frame_len > 0 && lrf.rp_pool.len < 9 * job.rf_rp_frame_len {
        lrf.rp_pool.resize(9 * job.rf_rp_frame_len, kometa_video::Av1TempMvBlock { mv: kometa_video::av1_mv_zero(), ref_idx: 0 });
    }
    for si in 0..job.rp_slots.len {
        let s64: i64 = job.rp_slots[si];
        let base = s64 * job.rf_rp_frame_len;
        let sbase = si * job.rf_rp_frame_len;
        if base >= 0 && base + job.rf_rp_frame_len <= lrf.rp_pool.len && sbase + job.rf_rp_frame_len <= job.rp_blocks.len {
            for k in 0..job.rf_rp_frame_len { lrf.rp_pool[base + k] = job.rp_blocks[sbase + k]; }
        }
    }
}

fn mt_worker_setup(
    lw:  kometa_video::Av1TileWork&,
    lrf: kometa_video::Av1RefMvFrame&,
    job: const Av1MtTileJob&,
) {
    lw.bd = job.dec.seq.bit_depth;
    kometa_video::av1_dec_alloc_frame_buffers(lw, job.dec.seq, job.dec.hdr);
    mt_worker_ensure_pools(lw, job);
    mt_worker_copy_refs(lw, job);
    mt_worker_clear_cur(lw);
    lw.restore_planes = job.restore_planes;
    lw.lf_sharpness = job.lf_sharpness;
    lw.lf_lut = job.lf_lut;
    lw.lflvl_frame = job.lflvl_frame;
    lw.dq_frame = job.dq_frame;
    lw.jnt_weights = job.jnt_weights;
    lw.gmv_warp_allow = job.gmv_warp_allow;
    lw.ref_scale_x = job.ref_scale_x;
    lw.ref_step_x = job.ref_step_x;
    lw.ref_scale_y = job.ref_scale_y;
    lw.ref_step_y = job.ref_step_y;
    lw.ref_poc = job.ref_poc;
    lw.ref_slot = job.ref_slot;
    lw.in_cdf = job.in_cdf;
    lw.prev_seg.clear();
    if job.prev_seg.len > 0 { lw.prev_seg.append(job.prev_seg[..]); }
    lw.cur_seg.clear();
    if job.cur_seg.len > 0 { lw.cur_seg.append(job.cur_seg[..]); }
    let sent = kometa_video::Av1LrUnit { rest_type: 255 };
    for i in 0..lw.lr_masks.len {
        for k in 12 { lw.lr_masks[i].lr[k] = sent; }
    }
    let is_ki = job.dec.hdr.frame_type == kometa_video::AV1_FRAME_KEY || job.dec.hdr.frame_type == kometa_video::AV1_FRAME_INTRA;
    for tr in 0..job.dec.hdr.tiling.rows {
        for c in 0..lw.sb128w {
            kometa_video::av1_reset_block_ctx(lw.a_ctx[tr * (lw.sb128w as! i64) + c], is_ki);
        }
    }
    if lw.ts.len < 1 { lw.ts.resize(1, kometa_video::Av1TileState {}); }
    lw.ts[0] = job.ts;
    mt_worker_setup_rf(lrf, job);
}

fn mt_extract_actx_tx(
    lw: const kometa_video::Av1TileWork&,
    ts: const kometa_video::Av1TileState&,
) -> u8[], u8[] {
    let mi_w = ts.col_end - ts.col_start;
    guard mi_w > 0 else { return [], []; }
    var ay: u8[>..] = [];
    var au: u8[>..] = [];
    ay.resize(mi_w, 2);
    au.resize(mi_w, 1);
    let tr64:  i64 = ts.row;
    let sbw64: i64 = lw.sb128w;
    for dx in 0..mi_w {
        let mix = ts.col_start + dx;
        let a_off = tr64 * sbw64 + (mix >> 5);
        let sub_x = (mix & 31) as! i64;
        if a_off >= 0 && a_off < lw.a_ctx.len {
            ay[dx] = lw.a_ctx[a_off].tx_lpf_y[sub_x];
            au[dx] = lw.a_ctx[a_off].tx_lpf_uv[sub_x >> (lw.ss_hor as! u32)];
        }
    }
    return copy(ay), copy(au);
}

fn mt_lr_sb_active(u: const kometa_video::Av1Restoration&) -> bool {
    for k in 12 {
        if u.lr[k].rest_type != 255 { return true; }
    }
    return false;
}

fn mt_extract_sbs(
    lw: const kometa_video::Av1TileWork&,
    ts: const kometa_video::Av1TileState&,
) -> Av1MtLfEntry[], Av1MtLrEntry[] {
    let sbx0:  i64 = ts.col_start >> 5;
    let sbx1:  i64 = (ts.col_end + 31) >> 5;
    let sby0:  i64 = ts.row_start >> 5;
    let sby1:  i64 = (ts.row_end + 31) >> 5;
    let sbw64: i64 = lw.sb128w;
    var lf_out: Av1MtLfEntry[>..] = [];
    for sy in sby0..sby1 {
        for sx in sbx0..sbx1 {
            let idx = sy * sbw64 + sx;
            if idx >= 0 && idx < lw.lf_masks.len {
                lf_out.push(Av1MtLfEntry { sb_idx: idx, f: lw.lf_masks[idx] });
            }
        }
    }
    var lr_out: Av1MtLrEntry[>..] = [];
    for i in 0..lw.lr_masks.len {
        if mt_lr_sb_active(lw.lr_masks[i]) {
            lr_out.push(Av1MtLrEntry { sb_idx: i, r: lw.lr_masks[i] });
        }
    }
    return copy(lf_out), copy(lr_out);
}

fn mt_extract_tmv(
    lrf: const kometa_video::Av1RefMvFrame&,
    ts:  const kometa_video::Av1TileState&,
) -> kometa_video::Av1TempMvBlock[] {
    let x0 = ts.col_start >> 1;
    let y0 = ts.row_start >> 1;
    let w8 = kometa_video::imin(ts.col_end >> 1, lrf.iw8) - x0;
    let h8 = kometa_video::imin(ts.row_end >> 1, lrf.ih8) - y0;
    guard w8 > 0 && h8 > 0 else { return []; }
    var rp: kometa_video::Av1TempMvBlock[>..] = [];
    rp.resize((w8 as! i64) * h8, kometa_video::Av1TempMvBlock { mv: kometa_video::av1_mv_zero(), ref_idx: 0 });
    let base: i64 = lrf.cur_rp_slot * lrf.rp_frame_len;
    for r in 0..h8 {
        let srow = base + (y0 + r) * lrf.rp_stride + x0;
        let drow = r * w8;
        for c in 0..w8 { rp[drow + c] = lrf.rp_pool[srow + c]; }
    }
    return copy(rp);
}

fn mt_extract_planes_8(
    lw:   const kometa_video::Av1TileWork&,
    px0:  i64, py0: i64, pw: i64, ph: i64,
    cpx0: i64, cpy0: i64, cpw: i64, cph: i64,
) -> u8[], u8[], u8[] {
    let sy = lw.cur_slot * lw.slot_cap_y;
    let suv = lw.cur_slot * lw.slot_cap_uv;
    let y8 = mt_pack_u8_rect(lw.pool_y[..], sy, lw.y_stride, px0, py0, pw, ph);
    if !lw.has_chroma {
        let eu: u8[] = [];
        let ev: u8[] = [];
        return y8, eu, ev;
    }
    let u8_ = mt_pack_u8_rect(lw.pool_u[..], suv, lw.uv_stride, cpx0, cpy0, cpw, cph);
    let v8 = mt_pack_u8_rect(lw.pool_v[..], suv, lw.uv_stride, cpx0, cpy0, cpw, cph);
    return y8, u8_, v8;
}

fn mt_extract_planes_16(
    lw:   const kometa_video::Av1TileWork&,
    px0:  i64, py0: i64, pw: i64, ph: i64,
    cpx0: i64, cpy0: i64, cpw: i64, cph: i64,
) -> u16[], u16[], u16[] {
    let sy = lw.cur_slot * lw.slot_cap_y;
    let suv = lw.cur_slot * lw.slot_cap_uv;
    let y16 = mt_pack_u16_rect(lw.pool_y16[..], sy, lw.y_stride, px0, py0, pw, ph);
    if !lw.has_chroma {
        let eu: u16[] = [];
        let ev: u16[] = [];
        return y16, eu, ev;
    }
    let u16_ = mt_pack_u16_rect(lw.pool_u16[..], suv, lw.uv_stride, cpx0, cpy0, cpw, cph);
    let v16 = mt_pack_u16_rect(lw.pool_v16[..], suv, lw.uv_stride, cpx0, cpy0, cpw, cph);
    return y16, u16_, v16;
}

fn mt_finish_tile_result(
    lw:   const kometa_video::Av1TileWork&,
    lrf:  const kometa_video::Av1RefMvFrame&,
    job:  const Av1MtTileJob&,
    ts:   const kometa_video::Av1TileState&,
    px0:  i64, py0: i64, pw: i64, ph: i64,
    cpx0: i64, cpy0: i64, cpw: i64, cph: i64,
    y8:   u8[], u8_: u8[], v8: u8[],
    y16:  u16[], u16_: u16[], v16: u16[],
) -> Av1MtTileResult {
    let hdr = job.dec.hdr;
    let mi_w = ts.col_end - ts.col_start;
    let mi_h = ts.row_end - ts.row_start;
    let no_u8: u8[] = [];
    let seg_mi = if hdr.seg.enabled && lw.cur_seg.len > 0 { mt_pack_u8_rect(lw.cur_seg[..], 0, lw.b4_stride, ts.col_start, ts.row_start, mi_w, mi_h) } else { copy(no_u8) };
    let lf_lvl = mt_pack_lf_pair(lw.lf_level[..], lw.b4_stride, ts.col_start, ts.row_start, mi_w, mi_h, 0);
    let cx0: i64 = ts.col_start >> (lw.ss_hor as! u32);
    let cx1: i64 = (ts.col_end + lw.ss_hor) >> (lw.ss_hor as! u32);
    let cy0: i64 = ts.row_start >> (lw.ss_ver as! u32);
    let cy1: i64 = (ts.row_end + lw.ss_ver) >> (lw.ss_ver as! u32);
    let lf_lvl_uv = if lw.has_chroma {
        mt_pack_lf_pair(lw.lf_level[..], lw.b4_stride, cx0, cy0, cx1 - cx0, cy1 - cy0, 2)
    } else {
        copy(no_u8)
    };
    let align_h = ((lw.bh as! i64) + 31) & ~31;
    let tc64: i64 = ts.col;
    let tx_re_y = mt_pack_u8_rect(lw.tx_lpf_re_y[..], tc64 * align_h, align_h, ts.row_start, 0, mi_h, 1);
    let uv_h = align_h >> (lw.ss_ver as! u32);
    let uv_y0: i64 = ts.row_start >> (lw.ss_ver as! u32);
    let uv_y1: i64 = (ts.row_end + lw.ss_ver) >> (lw.ss_ver as! u32);
    let tx_re_uv = if hdr.lf.level_u != 0 || hdr.lf.level_v != 0 {
        mt_pack_u8_rect(lw.tx_lpf_re_uv[..], tc64 * uv_h, uv_h, uv_y0, 0, uv_y1 - uv_y0, 1)
    } else {
        copy(no_u8)
    };
    let ay, au = mt_extract_actx_tx(lw, ts);
    let lf_sb, lr_sb = mt_extract_sbs(lw, ts);
    let is_inter = hdr.frame_type != kometa_video::AV1_FRAME_KEY && hdr.frame_type != kometa_video::AV1_FRAME_INTRA;
    let do_tmv = job.dec.seq.ref_frame_mvs && hdr.refresh_frame_flags != 0 && is_inter;
    let no_tmv: kometa_video::Av1TempMvBlock[] = [];
    let tmv_rp = if do_tmv { mt_extract_tmv(lrf, ts) } else { copy(no_tmv) };
    return Av1MtTileResult {
        seq_gen:  job.seq_gen, tidx: job.tidx, ok: true, ts: ts, bd: lw.bd,
        px0:      px0, py0: py0, pw: pw, ph: ph, cpx0: cpx0, cpy0: cpy0, cpw: cpw, cph: cph,
        y8:       copy(y8), u8_: copy(u8_), v8: copy(v8), y16: copy(y16), u16_: copy(u16_), v16: copy(v16),
        mi_x0:    ts.col_start, mi_y0: ts.row_start, mi_w: mi_w, mi_h: mi_h,
        seg_mi:   copy(seg_mi), lf_lvl: copy(lf_lvl), lf_lvl_uv: copy(lf_lvl_uv), actx_tx_y: copy(ay), actx_tx_u: copy(au),
        tx_re_y:  copy(tx_re_y), tx_re_uv: copy(tx_re_uv), lf_sb: copy(lf_sb), lr_sb: copy(lr_sb),
        save_tmv: do_tmv, tmv_rp: copy(tmv_rp),
    };
}

fn mt_extract_result(
    lw:  const kometa_video::Av1TileWork&,
    lrf: const kometa_video::Av1RefMvFrame&,
    job: const Av1MtTileJob&,
    ok:  bool,
) -> Av1MtTileResult {
    let ts = lw.ts[0];
    if !ok { return Av1MtTileResult { seq_gen: job.seq_gen, tidx: job.tidx, ok: false, ts: ts, bd: lw.bd }; }
    let px0 = (ts.col_start as! i64) * 4;
    let py0 = (ts.row_start as! i64) * 4;
    let pw = ((ts.col_end - ts.col_start) as! i64) * 4;
    let ph = ((ts.row_end - ts.row_start) as! i64) * 4;
    let cpx0 = px0 >> (lw.ss_hor as! u32);
    let cpy0 = py0 >> (lw.ss_ver as! u32);
    let cpw = pw >> (lw.ss_hor as! u32);
    let cph = ph >> (lw.ss_ver as! u32);
    if lw.bd > 8 {
        let y16, u16_, v16 = mt_extract_planes_16(lw, px0, py0, pw, ph, cpx0, cpy0, cpw, cph);
        let no_u8: u8[] = [];
        return mt_finish_tile_result(
            lw, lrf, job, ts, px0, py0, pw, ph, cpx0, cpy0, cpw, cph,
            copy(no_u8), copy(no_u8), copy(no_u8), copy(y16), copy(u16_), copy(v16),
        );
    }
    let y8, u8_, v8 = mt_extract_planes_8(lw, px0, py0, pw, ph, cpx0, cpy0, cpw, cph);
    let no_u16: u16[] = [];
    return mt_finish_tile_result(
        lw, lrf, job, ts, px0, py0, pw, ph, cpx0, cpy0, cpw, cph,
        copy(y8), copy(u8_), copy(v8), copy(no_u16), copy(no_u16), copy(no_u16),
    );
}

thread_fn av1_mt_worker() {
    var lw = kometa_video::Av1TileWork {};
    var lrf = kometa_video::Av1RefMvFrame {};
    var lwm = kometa_video::Av1WedgeMaster { data: [] };
    kometa_video::av1_work_init(lw);
    kometa_video::av1_wedge_master_init(lwm);
    loop {
        let job = qget<Av1MtTileJob>();
        if job.quit { break; }
        mt_worker_setup(lw, lrf, job);
        let ok = kometa_video::av1_dec_decode_single_tile(job.dec, lw, lrf, lwm, job.tile_bytes, 0);
        qput(mt_extract_result(lw, lrf, job, ok));
    }
}

fn mt_merge_lf_entry(dst: kometa_video::Av1Filter&, src: const kometa_video::Av1Filter&) {
    for k in 384 { dst.filter_y[k] |= src.filter_y[k]; }
    for k in 256 { dst.filter_uv[k] |= src.filter_uv[k]; }
    for k in 32 { dst.noskip_mask[k] |= src.noskip_mask[k]; }
    for q in 4 {
        if src.cdef_idx[q] != -1 { dst.cdef_idx[q] = src.cdef_idx[q]; }
    }
}

fn mt_merge_lr_entry(dst: kometa_video::Av1Restoration&, src: const kometa_video::Av1Restoration&) {
    for k in 12 {
        if src.lr[k].rest_type != 255 { dst.lr[k] = src.lr[k]; }
    }
}

fn mt_merge_actx_tx(w: kometa_video::Av1TileWork&, res: const Av1MtTileResult&) {
    let tr64 = res.ts.row as! i64;
    let mi_w = res.mi_w as! i64;
    guard mi_w > 0 && res.actx_tx_y.len == mi_w && res.actx_tx_u.len == mi_w else { return; }
    let sbw64: i64 = w.sb128w;
    for dx in 0..mi_w {
        let mix = res.mi_x0 + (dx as! i32);
        let a_off = tr64 * sbw64 + (mix >> 5);
        let sub_x = (mix & 31) as! i64;
        if a_off >= 0 && a_off < w.a_ctx.len {
            w.a_ctx[a_off].tx_lpf_y[sub_x] = res.actx_tx_y[dx];
            w.a_ctx[a_off].tx_lpf_uv[sub_x >> (w.ss_hor as! u32)] = res.actx_tx_u[dx];
        }
    }
}

fn mt_merge_tmv(rf: kometa_video::Av1RefMvFrame&, res: const Av1MtTileResult&) {
    guard res.save_tmv && res.tmv_rp.len > 0 else { return; }
    let x0 = res.ts.col_start >> 1;
    let y0 = res.ts.row_start >> 1;
    let w8 = kometa_video::imin(res.ts.col_end >> 1, rf.iw8) - x0;
    let h8 = kometa_video::imin(res.ts.row_end >> 1, rf.ih8) - y0;
    guard w8 > 0 && h8 > 0 && (w8 as! i64) * h8 <= res.tmv_rp.len else { return; }
    let base: i64 = rf.cur_rp_slot * rf.rp_frame_len;
    guard base >= 0 && base + (y0 + h8 - 1) * rf.rp_stride + x0 + w8 <= rf.rp_pool.len else { return; }
    for r in 0..h8 {
        let drow = base + (y0 + r) * rf.rp_stride + x0;
        let srow = r * w8;
        for c in 0..w8 { rf.rp_pool[drow + c] = res.tmv_rp[srow + c]; }
    }
}

fn mt_merge_tile_pixels(w: kometa_video::Av1TileWork&, res: const Av1MtTileResult&) {
    let sy = w.cur_slot * w.slot_cap_y;
    let suv = w.cur_slot * w.slot_cap_uv;
    if res.bd > 8 {
        mt_unpack_u16_rect(w.pool_y16[..], sy, w.y_stride, res.px0, res.py0, res.pw, res.ph, res.y16, 0);
        if w.has_chroma {
            mt_unpack_u16_rect(w.pool_u16[..], suv, w.uv_stride, res.cpx0, res.cpy0, res.cpw, res.cph, res.u16_, 0);
            mt_unpack_u16_rect(w.pool_v16[..], suv, w.uv_stride, res.cpx0, res.cpy0, res.cpw, res.cph, res.v16, 0);
        }
        return;
    }
    mt_unpack_u8_rect(w.pool_y[..], sy, w.y_stride, res.px0, res.py0, res.pw, res.ph, res.y8, 0);
    if w.has_chroma {
        mt_unpack_u8_rect(w.pool_u[..], suv, w.uv_stride, res.cpx0, res.cpy0, res.cpw, res.cph, res.u8_, 0);
        mt_unpack_u8_rect(w.pool_v[..], suv, w.uv_stride, res.cpx0, res.cpy0, res.cpw, res.cph, res.v8, 0);
    }
}

fn mt_merge_tile_lf(
    w:   kometa_video::Av1TileWork&,
    hdr: const kometa_video::Av1FrameHeader&,
    res: const Av1MtTileResult&,
) {
    mt_unpack_lf_pair(w.lf_level[..], w.b4_stride, res.mi_x0, res.mi_y0, res.mi_w, res.mi_h, 0, res.lf_lvl);
    if w.has_chroma && res.lf_lvl_uv.len > 0 {
        let cx0: i64 = res.mi_x0 >> (w.ss_hor as! u32);
        let cx1: i64 = (res.mi_x0 + res.mi_w + w.ss_hor) >> (w.ss_hor as! u32);
        let cy0: i64 = res.mi_y0 >> (w.ss_ver as! u32);
        let cy1: i64 = (res.mi_y0 + res.mi_h + w.ss_ver) >> (w.ss_ver as! u32);
        mt_unpack_lf_pair(w.lf_level[..], w.b4_stride, cx0, cy0, cx1 - cx0, cy1 - cy0, 2, res.lf_lvl_uv);
    }
    let align_h = ((w.bh as! i64) + 31) & ~31;
    let tc64: i64 = res.ts.col;
    mt_unpack_u8_rect(w.tx_lpf_re_y[..], tc64 * align_h, align_h, res.mi_y0, 0, res.mi_h, 1, res.tx_re_y, 0);
    if (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) && res.tx_re_uv.len > 0 {
        let uv_h = align_h >> (w.ss_ver as! u32);
        let uv_y0: i64 = res.mi_y0 >> (w.ss_ver as! u32);
        let uv_y1: i64 = (res.mi_y0 + res.mi_h + w.ss_ver) >> (w.ss_ver as! u32);
        mt_unpack_u8_rect(w.tx_lpf_re_uv[..], tc64 * uv_h, uv_h, uv_y0, 0, uv_y1 - uv_y0, 1, res.tx_re_uv, 0);
    }
}

fn mt_merge_tile_result(
    w:   kometa_video::Av1TileWork&,
    rf:  kometa_video::Av1RefMvFrame&,
    hdr: const kometa_video::Av1FrameHeader&,
    res: const Av1MtTileResult&,
) {
    if res.tidx >= 0 && res.tidx < w.ts.len { w.ts[res.tidx] = res.ts; }
    mt_merge_tile_pixels(w, res);
    if hdr.seg.enabled && res.seg_mi.len > 0 {
        mt_unpack_u8_rect(w.cur_seg[..], 0, w.b4_stride, res.mi_x0, res.mi_y0, res.mi_w, res.mi_h, res.seg_mi, 0);
    }
    mt_merge_tile_lf(w, hdr, res);
    mt_merge_actx_tx(w, res);
    for i in 0..res.lf_sb.len {
        let e .= res.lf_sb[i];
        if e.sb_idx >= 0 && e.sb_idx < w.lf_masks.len { mt_merge_lf_entry(w.lf_masks[e.sb_idx], e.f); }
    }
    for i in 0..res.lr_sb.len {
        let e .= res.lr_sb[i];
        if e.sb_idx >= 0 && e.sb_idx < w.lr_masks.len { mt_merge_lr_entry(w.lr_masks[e.sb_idx], e.r); }
    }
    mt_merge_tmv(rf, res);
}

fn mt_decode_inline(
    dec: kometa_video::Av1Decoder&,
    w:   kometa_video::Av1TileWork&,
    rf:  kometa_video::Av1RefMvFrame&,
    wm:  const kometa_video::Av1WedgeMaster&,
    pkt: const u8[:],
) -> bool {
    let nt = dec.n_tiles_exp as! i64;
    for tidx in 0..nt {
        if !kometa_video::av1_dec_decode_single_tile(dec, w, rf, wm, pkt, tidx) { return false; }
    }
    return true;
}

fn mt_decode_parallel(
    pool: Av1MtPool&,
    dec:  kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    pkt:  const u8[:],
) -> bool {
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    let nt = dec.n_tiles_exp as! i64;
    var pack = Av1MtFramePack {};
    mt_pack_frame_refs(dec, w, pack);
    mt_pack_frame_rps(rf, pack);
    for tidx in 0..nt {
        let _ = qput(mt_make_tile_job(dec, w, rf, pack, pkt, tidx, gen));
    }
    var all_ok = true;
    for _ in 0..nt {
        let res = qget<Av1MtTileResult>();
        if res.seq_gen == gen && res.ok {
            mt_merge_tile_result(w, rf, dec.hdr, res);
        } else {
            all_ok = false;
        }
    }
    return all_ok;
}

// Initializes persistent worker threads (`n_workers`) for multi-tile AV1 decoding.
fn av1_mt_init(pool: Av1MtPool&, n_workers: i64) {
    av1_mt_shutdown(pool);
    let cnt = if n_workers > 16 { 16 } else if n_workers > 1 { n_workers } else { 0 };
    for _ in 0..cnt {
        pool.workers.push(thread_spawn(av1_mt_worker));
    }
    pool.num_workers = cnt;
}

// Stops all worker threads in `pool` and joins them cleanly.
fn av1_mt_shutdown(pool: Av1MtPool&) {
    for _ in 0..pool.workers.len {
        let _ = qput(Av1MtTileJob { quit: true });
    }
    for i in 0..pool.workers.len {
        let _ = thread_wait(pool.workers[i]);
    }
    pool.workers.clear();
    pool.num_workers = 0;
}

fn mt_run_tile_frame(
    pool:      Av1MtPool&,
    dec:       kometa_video::Av1Decoder&,
    w:         kometa_video::Av1TileWork&,
    rf:        kometa_video::Av1RefMvFrame&,
    wm:        const kometa_video::Av1WedgeMaster&,
    lr:        kometa_video::Av1LrScratch&,
    pkt:       const u8[:],
    out:       kometa_video::VideoFrame&,
    shown_any: bool&,
) -> kometa_video::VideoError {
    let ok_tiles = if dec.n_tiles_exp > 1 && pool.num_workers > 1 {
        mt_decode_parallel(pool, dec, w, rf, pkt)
    } else {
        mt_decode_inline(dec, w, rf, wm, pkt)
    };
    if !ok_tiles {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return kometa_video::VideoError.CorruptedBitstream;
    }
    return kometa_video::av1_dec_finish_tile_frame(dec, w, rf, lr, out, shown_any);
}

// Decodes one AV1 temporal unit packet using parallel tile workers when a frame has >1 tile and `pool.num_workers > 1`.
// Integration note: `kometa_av::AvSession` currently invokes `s.dec.decode_packet` internally inside its Sans-IO demux loop;
// wiring `Av1MtPool` into `app/main.goose::video_worker` cleanly only requires `AvSession` / `VideoDecoder` to accept an optional
// AV1 packet decode hook or `Av1MtPool` handle without duplicating container demuxing in `app/`.
fn av1_mt_decode_packet(
    pool: Av1MtPool&,
    dec:  kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    wm:   const kometa_video::Av1WedgeMaster&,
    lr:   kometa_video::Av1LrScratch&,
    pkt:  const u8[:],
    out:  kometa_video::VideoFrame&,
) -> kometa_video::VideoError {
    dec.last_shown = false;
    guard pkt.len > 0 else { return kometa_video::VideoError.CorruptedBitstream; }
    var pos: i64 = 0;
    var shown_any = false;
    let pkt_end = pkt.len;
    for _ in 0..pkt_end {
        if pos >= pkt_end { break; }
        let err, ready = kometa_video::av1_dec_setup_tile_frame(dec, w, rf, pkt, pos, out, shown_any);
        if !kometa_video::ok(err) { return err; }
        if !ready { break; }
        let ferr = mt_run_tile_frame(pool, dec, w, rf, wm, lr, pkt, out, shown_any);
        if !kometa_video::ok(ferr) { return ferr; }
    }
    dec.last_shown = shown_any;
    return kometa_video::VideoError.Ok;
}
