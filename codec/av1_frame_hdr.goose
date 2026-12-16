// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 uncompressed frame header and tile group header parsers.
namespace kometa_video;

fn av1_opt_su(br: Av1BitReader&, src: const u8[:], n: i64) -> i32 {
    if av1_br_read_bit(br, src) == 0 { return 0; }
    return av1_br_read_su(br, src, n) as! i32;
}

fn av1_parse_superres_and_render(
    seq:     const Av1SequenceHeader&,
    hdr:     Av1FrameHeader&,
    br:      Av1BitReader&,
    src:     const u8[:],
    read_rs: bool,
) {
    hdr.superres_enabled = seq.super_res && av1_br_read_bit(br, src) != 0;
    if hdr.superres_enabled {
        let d = 9 + (av1_br_read_bits(br, src, 3) as! i32);
        hdr.superres_denom = d;
        let min_w = if hdr.width[1] < 16 { hdr.width[1] } else { 16 };
        let scaled = (hdr.width[1] * 8 + (d >> 1)) / d;
        hdr.width[0] = if scaled > min_w { scaled } else { min_w };
    } else {
        hdr.superres_denom = 8;
        hdr.width[0] = hdr.width[1];
    }
    if !read_rs { return; }
    if av1_br_read_bit(br, src) != 0 {
        hdr.render_width = (av1_br_read_bits(br, src, 16) as! i32) + 1;
        hdr.render_height = (av1_br_read_bits(br, src, 16) as! i32) + 1;
    } else {
        hdr.render_width = hdr.width[1];
        hdr.render_height = hdr.height;
    }
}

fn av1_try_ref_frame_size(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> i32 {
    for i in 7 {
        if av1_br_read_bit(br, src) == 0 { continue; }
        let ridx = hdr.refidx[i];
        guard ridx >= 0 && ridx < 8 && refs[ridx].valid else { return -1; }
        let rm = refs[ridx];
        guard rm.width <= seq.max_width && rm.height <= seq.max_height else { return -1; }
        hdr.width[1] = rm.width;
        hdr.height = rm.height;
        hdr.render_width = rm.render_width;
        hdr.render_height = rm.render_height;
        av1_parse_superres_and_render(seq, hdr, br, src, false);
        return 1;
    }
    return 0;
}

fn av1_parse_frame_size(
    seq:     const Av1SequenceHeader&,
    hdr:     Av1FrameHeader&,
    refs:    const Av1RefMeta[:],
    br:      Av1BitReader&,
    src:     const u8[:],
    use_ref: bool,
) -> bool {
    if use_ref {
        let got = av1_try_ref_frame_size(seq, hdr, refs, br, src);
        if got < 0 { return false; }
        if got > 0 { return !br.overread; }
    }
    if hdr.frame_size_override {
        hdr.width[1] = (av1_br_read_bits(br, src, seq.width_n_bits) as! i32) + 1;
        hdr.height = (av1_br_read_bits(br, src, seq.height_n_bits) as! i32) + 1;
        guard hdr.width[1] <= seq.max_width && hdr.height <= seq.max_height else { return false; }
    } else {
        hdr.width[1] = seq.max_width;
        hdr.height = seq.max_height;
    }
    av1_parse_superres_and_render(seq, hdr, br, src, true);
    return !br.overread;
}

fn av1_pick_ref_by_u(f_off: i32[:], sentinel: i32, pick_max: bool, init_u: u32) -> i32 {
    var best_idx: i32 = -1;
    var best_u = init_u;
    for j in 8 {
        if f_off[j] == sentinel { continue; }
        let u = f_off[j] as! u32;
        if (!pick_max && u < best_u) || (pick_max && u >= best_u) {
            best_u = u;
            best_idx = j as! i32;
        }
    }
    if best_idx >= 0 { f_off[best_idx] = sentinel; }
    return best_idx;
}

fn av1_resolve_short_refs(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, refs: const Av1RefMeta[:]) -> bool {
    var f_off:        i32[8] = [0; 8];
    var earliest_ref: i32    = 0;
    var earliest_val: i32    = 0x7fffffff;
    for i in 8 {
        guard refs[i].valid else { return false; }
        let d = av1_get_poc_diff(seq.order_hint_n_bits, refs[i].frame_offset, hdr.frame_offset);
        f_off[i] = d;
        if d < earliest_val {
            earliest_val = d;
            earliest_ref = i as! i32;
        }
    }
    let sentinel: i32 = -0x7fffffff;
    f_off[hdr.refidx[0]] = sentinel;
    f_off[hdr.refidx[3]] = sentinel;

    hdr.refidx[6] = av1_pick_ref_by_u(f_off[..], sentinel, true, 0);
    for slot in 4..6 { hdr.refidx[slot] = av1_pick_ref_by_u(f_off[..], sentinel, false, 255); }
    for slot in 1..7 {
        if hdr.refidx[slot] >= 0 { continue; }
        let picked = av1_pick_ref_by_u(f_off[..], sentinel, true, 0xffffff00);
        hdr.refidx[slot] = if picked >= 0 { picked } else { earliest_ref };
    }
    return true;
}

fn av1_parse_tile_uniform(
    ti:           Av1TileInfo&,
    sbw:          i32,
    sbh:          i32,
    min_l2_tiles: i32,
    br:           Av1BitReader&,
    src:          const u8[:],
) {
    ti.log2_cols = ti.min_log2_cols;
    while ti.log2_cols < ti.max_log2_cols && av1_br_read_bit(br, src) != 0 { ti.log2_cols += 1; }
    let tw = 1 + ((sbw - 1) >> (ti.log2_cols as! u32));
    ti.cols = 0;
    var sbx: i32 = 0;
    while sbx < sbw && ti.cols < 64 {
        ti.col_start_sb[ti.cols] = sbx;
        ti.cols += 1;
        sbx += tw;
    }
    let rem_l2 = min_l2_tiles - ti.log2_cols;
    ti.min_log2_rows = if rem_l2 > 0 { rem_l2 } else { 0 };
    ti.log2_rows = ti.min_log2_rows;
    while ti.log2_rows < ti.max_log2_rows && av1_br_read_bit(br, src) != 0 { ti.log2_rows += 1; }
    let th = 1 + ((sbh - 1) >> (ti.log2_rows as! u32));
    ti.rows = 0;
    var sby: i32 = 0;
    while sby < sbh && ti.rows < 64 {
        ti.row_start_sb[ti.rows] = sby;
        ti.rows += 1;
        sby += th;
    }
}

fn av1_read_tile_axis(
    starts: i32[:],
    total:  i32,
    max_sz: i32,
    br:     Av1BitReader&,
    src:    const u8[:],
) -> i32, i32 {
    var cnt:    i32 = 0;
    var widest: i32 = 0;
    var pos:    i32 = 0;
    while pos < total && cnt < 64 {
        let rem = total - pos;
        let bound = if rem < max_sz { rem } else { max_sz };
        let sz: i32 = if bound > 1 { 1 + (av1_br_read_ns(br, src, bound as! u64) as! i32) } else { 1 };
        starts[cnt] = pos;
        cnt += 1;
        pos += sz;
        if sz > widest { widest = sz; }
    }
    return cnt, widest;
}

fn av1_parse_tile_nonuniform(
    ti:           Av1TileInfo&,
    sbw:          i32,
    sbh:          i32,
    max_tw_sb:    i32,
    min_l2_tiles: i32,
    br:           Av1BitReader&,
    src:          const u8[:],
) {
    let cols, widest = av1_read_tile_axis(ti.col_start_sb[..], sbw, max_tw_sb, br, src);
    ti.cols = cols;
    ti.log2_cols = av1_tile_log2(1, ti.cols);
    var max_a = sbw * sbh;
    if min_l2_tiles > 0 { max_a >>= ((min_l2_tiles + 1) as! u32); }
    let mh_div = if widest > 0 { max_a / widest } else { 1 };
    let max_th_sb = if mh_div > 1 { mh_div } else { 1 };
    let rows, _ = av1_read_tile_axis(ti.row_start_sb[..], sbh, max_th_sb, br, src);
    ti.rows = rows;
    ti.log2_rows = av1_tile_log2(1, ti.rows);
}

fn av1_parse_tile_info(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) -> bool {
    var ti = Av1TileInfo {};
    ti.uniform = av1_br_read_bit(br, src) != 0;
    let sbsz_log2: i32 = if seq.sb128 { 7 } else { 6 };
    let sbsz_min1: i32 = (1 << (sbsz_log2 as! u32)) - 1;
    let sbw = (hdr.width[0] + sbsz_min1) >> (sbsz_log2 as! u32);
    let sbh = (hdr.height + sbsz_min1) >> (sbsz_log2 as! u32);
    let max_tw_sb:   i32 = 4096 >> (sbsz_log2 as! u32);
    let max_area_sb: i32 = (4096 * 2304) >> ((2 * sbsz_log2) as! u32);
    ti.min_log2_cols = av1_tile_log2(max_tw_sb, sbw);
    ti.max_log2_cols = av1_tile_log2(1, if sbw < 64 { sbw } else { 64 });
    ti.max_log2_rows = av1_tile_log2(1, if sbh < 64 { sbh } else { 64 });
    let area_l2 = av1_tile_log2(max_area_sb, sbw * sbh);
    let min_l2 = if area_l2 > ti.min_log2_cols { area_l2 } else { ti.min_log2_cols };

    if ti.uniform {
        av1_parse_tile_uniform(ti, sbw, sbh, min_l2, br, src);
    } else {
        av1_parse_tile_nonuniform(ti, sbw, sbh, max_tw_sb, min_l2, br, src);
    }
    ti.col_start_sb[ti.cols] = sbw;
    ti.row_start_sb[ti.rows] = sbh;
    if ti.log2_cols > 0 || ti.log2_rows > 0 {
        ti.context_update = av1_br_read_bits(br, src, ti.log2_cols + ti.log2_rows) as! i32;
        guard ti.context_update < ti.cols * ti.rows else { return false; }
        ti.n_bytes = (av1_br_read_bits(br, src, 2) as! i32) + 1;
    }
    hdr.tiling = ti;
    return !br.overread;
}

fn av1_parse_quant_params(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    var q = Av1QuantParams {};
    q.yac = av1_br_read_bits(br, src, 8) as! i32;
    q.ydc_delta = av1_opt_su(br, src, 7);
    if !seq.monochrome {
        let diff_uv = seq.separate_uv_delta_q && av1_br_read_bit(br, src) != 0;
        q.udc_delta = av1_opt_su(br, src, 7);
        q.uac_delta = av1_opt_su(br, src, 7);
        q.vdc_delta = if diff_uv { av1_opt_su(br, src, 7) } else { q.udc_delta };
        q.vac_delta = if diff_uv { av1_opt_su(br, src, 7) } else { q.uac_delta };
    }
    q.qm = av1_br_read_bit(br, src) != 0;
    if q.qm {
        q.qm_y = av1_br_read_bits(br, src, 4) as! i32;
        q.qm_u = av1_br_read_bits(br, src, 4) as! i32;
        q.qm_v = if seq.separate_uv_delta_q { av1_br_read_bits(br, src, 4) as! i32 } else { q.qm_u };
    }
    hdr.quant = q;
}

fn av1_opt_su_hit(br: Av1BitReader&, src: const u8[:], n: i64, hit: bool&) -> i32 {
    if av1_br_read_bit(br, src) == 0 { return 0; }
    hit = true;
    return av1_br_read_su(br, src, n) as! i32;
}

fn av1_read_seg_entry(seg_data: Av1SegData&, i: i64, br: Av1BitReader&, src: const u8[:]) {
    var e = Av1SegEntry {};
    var touched = false;
    e.delta_q = av1_opt_su_hit(br, src, 9, touched);
    e.delta_lf_y_v = av1_opt_su_hit(br, src, 7, touched);
    e.delta_lf_y_h = av1_opt_su_hit(br, src, 7, touched);
    e.delta_lf_u = av1_opt_su_hit(br, src, 7, touched);
    e.delta_lf_v = av1_opt_su_hit(br, src, 7, touched);
    if av1_br_read_bit(br, src) != 0 {
        e.ref_frame = av1_br_read_bits(br, src, 3) as! i32;
        touched = true;
        seg_data.preskip = true;
    }
    if av1_br_read_bit(br, src) != 0 { e.skip = true; touched = true; seg_data.preskip = true; }
    if av1_br_read_bit(br, src) != 0 { e.globalmv = true; touched = true; seg_data.preskip = true; }
    if touched { seg_data.last_active_segid = i as! i32; }
    seg_data.d[i] = e;
}

fn av1_parse_delta_q_lf(hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    if hdr.quant.yac == 0 { return; }
    hdr.delta_q_present = av1_br_read_bit(br, src) != 0;
    if !hdr.delta_q_present { return; }
    hdr.delta_q_res_log2 = av1_br_read_bits(br, src, 2) as! i32;
    if hdr.allow_intrabc { return; }
    hdr.delta_lf_present = av1_br_read_bit(br, src) != 0;
    if !hdr.delta_lf_present { return; }
    hdr.delta_lf_res_log2 = av1_br_read_bits(br, src, 2) as! i32;
    hdr.delta_lf_multi = av1_br_read_bit(br, src) != 0;
}

fn av1_compute_lossless_flags(hdr: Av1FrameHeader&, seg: Av1SegParams&) {
    let dl = hdr.quant.ydc_delta == 0 && hdr.quant.udc_delta == 0 && hdr.quant.uac_delta == 0 && hdr.quant.vdc_delta == 0 && hdr.quant.vac_delta == 0;
    hdr.all_lossless = true;
    for i in 8 {
        let q = if seg.enabled { av1_iclip(hdr.quant.yac + seg.seg_data.d[i].delta_q, 0, 255) } else { hdr.quant.yac };
        seg.qidx[i] = q;
        seg.lossless[i] = q == 0 && dl;
        if !seg.lossless[i] { hdr.all_lossless = false; }
    }
}

fn av1_parse_seg_params(hdr: Av1FrameHeader&, refs: const Av1RefMeta[:], br: Av1BitReader&, src: const u8[:]) -> bool {
    var seg = Av1SegParams {};
    seg.enabled = av1_br_read_bit(br, src) != 0;
    if seg.enabled {
        if hdr.primary_ref_frame == 7 {
            seg.update_map = true;
            seg.update_data = true;
        } else {
            seg.update_map = av1_br_read_bit(br, src) != 0;
            if seg.update_map { seg.temporal = av1_br_read_bit(br, src) != 0; }
            seg.update_data = av1_br_read_bit(br, src) != 0;
        }
        if seg.update_data {
            for i in 8 { av1_read_seg_entry(seg.seg_data, i, br, src); }
        } else {
            let pri = hdr.refidx[hdr.primary_ref_frame];
            guard pri >= 0 && pri < 8 && refs[pri].valid else { return false; }
            seg.seg_data = refs[pri].seg_data;
        }
    }
    av1_parse_delta_q_lf(hdr, br, src);
    av1_compute_lossless_flags(hdr, seg);
    hdr.seg = seg;
    return !br.overread;
}

fn av1_parse_lf_delta_updates(lf: Av1LfParams&, br: Av1BitReader&, src: const u8[:]) {
    lf.mode_ref_delta_enabled = av1_br_read_bit(br, src) != 0;
    if !lf.mode_ref_delta_enabled { return; }
    lf.mode_ref_delta_update = av1_br_read_bit(br, src) != 0;
    if !lf.mode_ref_delta_update { return; }
    for i in 8 {
        if av1_br_read_bit(br, src) != 0 {
            lf.mode_ref_deltas.ref_delta[i] = av1_br_read_su(br, src, 7) as! i32;
        }
    }
    for i in 2 {
        if av1_br_read_bit(br, src) != 0 {
            lf.mode_ref_deltas.mode_delta[i] = av1_br_read_su(br, src, 7) as! i32;
        }
    }
}

fn av1_parse_lf_params(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    var lf = Av1LfParams {};
    if hdr.all_lossless || hdr.allow_intrabc {
        lf.mode_ref_delta_enabled = true;
        lf.mode_ref_delta_update = true;
        hdr.lf = lf;
        return true;
    }
    lf.level_y[0] = av1_br_read_bits(br, src, 6) as! i32;
    lf.level_y[1] = av1_br_read_bits(br, src, 6) as! i32;
    if !seq.monochrome && (lf.level_y[0] != 0 || lf.level_y[1] != 0) {
        lf.level_u = av1_br_read_bits(br, src, 6) as! i32;
        lf.level_v = av1_br_read_bits(br, src, 6) as! i32;
    }
    lf.sharpness = av1_br_read_bits(br, src, 3) as! i32;
    if hdr.primary_ref_frame != 7 {
        let pri = hdr.refidx[hdr.primary_ref_frame];
        guard pri >= 0 && pri < 8 && refs[pri].valid else { return false; }
        lf.mode_ref_deltas = refs[pri].mode_ref_deltas;
    }
    av1_parse_lf_delta_updates(lf, br, src);
    hdr.lf = lf;
    return !br.overread;
}

fn av1_parse_cdef_params(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    if hdr.all_lossless || !seq.cdef || hdr.allow_intrabc { return; }
    hdr.cdef.damping = (av1_br_read_bits(br, src, 2) as! i32) + 3;
    hdr.cdef.n_bits = av1_br_read_bits(br, src, 2) as! i32;
    let cnt: i64 = 1 << (hdr.cdef.n_bits as! u32);
    for i in cnt {
        hdr.cdef.y_strength[i] = av1_br_read_bits(br, src, 6) as! i32;
        if !seq.monochrome { hdr.cdef.uv_strength[i] = av1_br_read_bits(br, src, 6) as! i32; }
    }
}

fn av1_parse_lr_unit_sizes(seq: const Av1SequenceHeader&, lr: Av1LrParams&, br: Av1BitReader&, src: const u8[:]) {
    var sz0: i32 = 6 + (if seq.sb128 { 1 } else { 0 });
    if av1_br_read_bit(br, src) != 0 {
        sz0 += 1;
        if !seq.sb128 && av1_br_read_bit(br, src) != 0 { sz0 += 1; }
    }
    lr.unit_size[0] = sz0;
    lr.unit_size[1] = sz0;
    let has_uv = lr.rest_type[1] != 0 || lr.rest_type[2] != 0;
    if has_uv && seq.ss_hor == 1 && seq.ss_ver == 1 && av1_br_read_bit(br, src) != 0 {
        lr.unit_size[1] -= 1;
    }
}

fn av1_parse_lr_and_txmode(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    var lr = Av1LrParams {};
    let allow_lr = (!hdr.all_lossless || hdr.width[0] != hdr.width[1]) && seq.restoration && !hdr.allow_intrabc;
    if allow_lr {
        lr.rest_type[0] = av1_br_read_bits(br, src, 2) as! i32;
        if !seq.monochrome {
            lr.rest_type[1] = av1_br_read_bits(br, src, 2) as! i32;
            lr.rest_type[2] = av1_br_read_bits(br, src, 2) as! i32;
        }
        if lr.rest_type[0] != 0 || lr.rest_type[1] != 0 || lr.rest_type[2] != 0 {
            av1_parse_lr_unit_sizes(seq, lr, br, src);
        }
    }
    hdr.lr = lr;
    if !hdr.all_lossless {
        hdr.txfm_mode = if av1_br_read_bit(br, src) != 0 { AV1_TX_SWITCHABLE } else { AV1_TX_LARGEST };
    }
}

fn av1_set_skip_mode_pair(hdr: Av1FrameHeader&, a: i32, b: i32) {
    hdr.skip_mode_refs[0] = if a < b { a } else { b };
    hdr.skip_mode_refs[1] = if a > b { a } else { b };
    hdr.skip_mode_allowed = true;
}

fn av1_find_skip_mode_before2(
    seq:        const Av1SequenceHeader&,
    hdr:        Av1FrameHeader&,
    refs:       const Av1RefMeta[:],
    off_before: i32,
    bef_idx:    i32,
) {
    var off_bef2: i32 = -1;
    var bef2_idx: i32 = 0;
    for i in 7 {
        let refpoc = refs[hdr.refidx[i]].frame_offset;
        if av1_get_poc_diff(seq.order_hint_n_bits, refpoc, off_before) >= 0 { continue; }
        if off_bef2 < 0 || av1_get_poc_diff(seq.order_hint_n_bits, refpoc, off_bef2) > 0 {
            off_bef2 = refpoc;
            bef2_idx = i as! i32;
        }
    }
    if off_bef2 >= 0 { av1_set_skip_mode_pair(hdr, bef_idx, bef2_idx); }
}

fn av1_scan_skip_refs(
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    refs:       const Av1RefMeta[:],
    off_before: i32&,
    off_after:  i32&,
    bef_idx:    i32&,
    aft_idx:    i32&,
) -> bool {
    for i in 7 {
        let r = hdr.refidx[i];
        guard r >= 0 && r < 8 && refs[r].valid else { return false; }
        let rp = refs[r].frame_offset;
        let diff = av1_get_poc_diff(seq.order_hint_n_bits, rp, hdr.frame_offset);
        if diff > 0 && (off_after < 0 || av1_get_poc_diff(seq.order_hint_n_bits, off_after, rp) > 0) {
            off_after = rp;
            aft_idx = i as! i32;
        } else if diff < 0 && (off_before < 0 || av1_get_poc_diff(seq.order_hint_n_bits, rp, off_before) > 0) {
            off_before = rp;
            bef_idx = i as! i32;
        }
    }
    return true;
}

fn av1_setup_skip_mode(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, refs: const Av1RefMeta[:]) -> bool {
    var off_before: i32 = -1;
    var off_after:  i32 = -1;
    var bef_idx:    i32 = 0;
    var aft_idx:    i32 = 0;
    if !av1_scan_skip_refs(seq, hdr, refs, off_before, off_after, bef_idx, aft_idx) { return false; }
    if off_before >= 0 && off_after >= 0 {
        av1_set_skip_mode_pair(hdr, bef_idx, aft_idx);
    } else if off_before >= 0 {
        av1_find_skip_mode_before2(seq, hdr, refs, off_before, bef_idx);
    }
    return true;
}

fn av1_parse_gmv_entry(
    hdr:  const Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    i:    i64,
    br:   Av1BitReader&,
    src:  const u8[:],
) -> Av1WarpedParams, bool {
    var wm = Av1WarpedParams {};
    if av1_br_read_bit(br, src) == 0 {
        wm.wm_type = AV1_WM_IDENTITY;
        return wm, true;
    }
    wm.wm_type = if av1_br_read_bit(br, src) != 0 {
        AV1_WM_ROT_ZOOM
    } else if av1_br_read_bit(br, src) != 0 {
        AV1_WM_TRANSLATION
    } else {
        AV1_WM_AFFINE
    };
    var ref_wm = Av1WarpedParams {};
    if hdr.primary_ref_frame != 7 {
        let pri = hdr.refidx[hdr.primary_ref_frame];
        guard pri >= 0 && pri < 8 && refs[pri].valid else { return wm, false; }
        ref_wm = refs[pri].gmv[i];
    }
    var bits:  i64 = if hdr.hp { 9 } else { 8 };
    var shift: i64 = if hdr.hp { 13 } else { 14 };
    if wm.wm_type >= AV1_WM_ROT_ZOOM {
        wm.matrix[2] = 65536 + 2 * av1_br_read_subexp(br, src, (ref_wm.matrix[2] - 65536) >> 1, 12);
        wm.matrix[3] = 2 * av1_br_read_subexp(br, src, ref_wm.matrix[3] >> 1, 12);
        bits = 12;
        shift = 10;
    }
    if wm.wm_type == AV1_WM_AFFINE {
        wm.matrix[4] = 2 * av1_br_read_subexp(br, src, ref_wm.matrix[4] >> 1, 12);
        wm.matrix[5] = 65536 + 2 * av1_br_read_subexp(br, src, (ref_wm.matrix[5] - 65536) >> 1, 12);
    } else {
        wm.matrix[4] = -wm.matrix[3];
        wm.matrix[5] = wm.matrix[2];
    }
    wm.matrix[0] = av1_br_read_subexp(br, src, ref_wm.matrix[0] >> (shift as! u32), bits) << (shift as! u32);
    wm.matrix[1] = av1_br_read_subexp(br, src, ref_wm.matrix[1] >> (shift as! u32), bits) << (shift as! u32);
    return wm, !br.overread;
}

fn av1_parse_grain_points(
    vals:   u8[:],
    scales: u8[:],
    n_max:  i32,
    br:     Av1BitReader&,
    src:    const u8[:],
) -> i32, bool {
    let n = av1_br_read_bits(br, src, 4) as! i32;
    guard n >= 0 && n <= n_max && n <= vals.len && n <= scales.len else {
        return 0, false;
    }
    var prev: i32 = -1;
    for i in n {
        let v = av1_br_read_bits(br, src, 8) as! i32;
        if v <= prev { return 0, false; }
        prev = v;
        vals[i] = v as! u8;
        scales[i] = av1_br_read_bits(br, src, 8) as! u8;
    }
    return n, !br.overread;
}

fn av1_parse_grain_ar_coeffs(
    dst: i8[:],
    n:   i32,
    br:  Av1BitReader&,
    src: const u8[:],
) -> bool {
    guard n >= 0 && n <= dst.len else { return false; }
    for i in n {
        let v = av1_br_read_bits(br, src, 8) as! i32;
        dst[i] = (v - 128) as! i8;
    }
    return !br.overread;
}

fn av1_parse_grain_chroma_mult(
    enabled:   bool,
    mult:      i32&,
    luma_mult: i32&,
    offset:    i32&,
    br:        Av1BitReader&,
    src:       const u8[:],
) {
    if !enabled { return; }
    mult = av1_br_read_bits(br, src, 8) as! i32;
    luma_mult = av1_br_read_bits(br, src, 8) as! i32;
    offset = av1_br_read_bits(br, src, 9) as! i32;
}

fn av1_parse_grain_curves(
    seq: const Av1SequenceHeader&,
    fg:  Av1FilmGrainParams&,
    br:  Av1BitReader&,
    src: const u8[:],
) -> bool {
    let ny, ok_y = av1_parse_grain_points(fg.point_y_val[..], fg.point_y_scale[..], 14, br, src);
    if !ok_y { return false; }
    fg.num_y_points = ny;
    fg.chroma_scaling_from_luma = if seq.monochrome { false } else { av1_br_read_bit(br, src) != 0 };
    if seq.monochrome || fg.chroma_scaling_from_luma || (seq.ss_hor == 1 && seq.ss_ver == 1 && fg.num_y_points == 0) {
        fg.num_cb_points = 0;
        fg.num_cr_points = 0;
        return !br.overread;
    }
    let ncb, ok_cb = av1_parse_grain_points(fg.point_cb_val[..], fg.point_cb_scale[..], 10, br, src);
    if !ok_cb { return false; }
    fg.num_cb_points = ncb;
    let ncr, ok_cr = av1_parse_grain_points(fg.point_cr_val[..], fg.point_cr_scale[..], 10, br, src);
    if !ok_cr { return false; }
    fg.num_cr_points = ncr;
    return !br.overread;
}

fn av1_parse_grain_ar_and_mults(
    fg:  Av1FilmGrainParams&,
    br:  Av1BitReader&,
    src: const u8[:],
) -> bool {
    fg.grain_scaling_minus_8 = av1_br_read_bits(br, src, 2) as! i32;
    fg.ar_coeff_lag = av1_br_read_bits(br, src, 2) as! i32;
    let num_pos_luma = 2 * fg.ar_coeff_lag * (fg.ar_coeff_lag + 1);
    let num_pos_chroma = if fg.num_y_points > 0 {
        if !av1_parse_grain_ar_coeffs(fg.ar_coeffs_y[..], num_pos_luma, br, src) { return false; }
        num_pos_luma + 1
    } else {
        num_pos_luma
    };
    if fg.chroma_scaling_from_luma || fg.num_cb_points > 0 {
        if !av1_parse_grain_ar_coeffs(fg.ar_coeffs_cb[..], num_pos_chroma, br, src) { return false; }
    }
    if fg.chroma_scaling_from_luma || fg.num_cr_points > 0 {
        if !av1_parse_grain_ar_coeffs(fg.ar_coeffs_cr[..], num_pos_chroma, br, src) { return false; }
    }
    fg.ar_coeff_shift_minus_6 = av1_br_read_bits(br, src, 2) as! i32;
    fg.grain_scale_shift = av1_br_read_bits(br, src, 2) as! i32;
    av1_parse_grain_chroma_mult(fg.num_cb_points > 0, fg.cb_mult, fg.cb_luma_mult, fg.cb_offset, br, src);
    av1_parse_grain_chroma_mult(fg.num_cr_points > 0, fg.cr_mult, fg.cr_luma_mult, fg.cr_offset, br, src);
    fg.overlap_flag = av1_br_read_bit(br, src) != 0;
    fg.clip_to_restricted_range = av1_br_read_bit(br, src) != 0;
    return !br.overread;
}

fn av1_copy_ref_grain(
    seed: u16,
    refs: const Av1RefMeta[:],
    ridx: i32,
) -> Av1FilmGrainParams, bool {
    guard ridx >= 0 && ridx < refs.len && refs[ridx].valid else {
        return Av1FilmGrainParams {}, false;
    }
    var fg = refs[ridx].film_grain;
    fg.apply_grain = true;
    fg.grain_seed = seed;
    fg.update_grain = false;
    fg.ref_idx = ridx;
    return fg, true;
}

fn av1_parse_film_grain_params(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    hdr.film_grain = Av1FilmGrainParams {};
    hdr.film_grain_present = false;
    if !(seq.film_grain_present && (hdr.show_frame || hdr.showable_frame)) {
        return !br.overread;
    }
    if av1_br_read_bit(br, src) == 0 {
        return !br.overread;
    }
    var fg = Av1FilmGrainParams {};
    fg.apply_grain = true;
    fg.grain_seed = av1_br_read_bits(br, src, 16) as! u16;
    fg.update_grain = if hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH {
        av1_br_read_bit(br, src) != 0
    } else {
        true
    };
    if !fg.update_grain {
        let ridx = av1_br_read_bits(br, src, 3) as! i32;
        if br.overread { return false; }
        let copied, ok_ref = av1_copy_ref_grain(fg.grain_seed, refs, ridx);
        if !ok_ref { return false; }
        hdr.film_grain = copied;
        hdr.film_grain_present = true;
        return true;
    }
    if !av1_parse_grain_curves(seq, fg, br, src) { return false; }
    if !av1_parse_grain_ar_and_mults(fg, br, src) { return false; }
    hdr.film_grain = fg;
    hdr.film_grain_present = true;
    return true;
}

fn av1_parse_gmv_and_grain(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    if hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH {
        for i in 7 {
            let wm, ok_wm = av1_parse_gmv_entry(hdr, refs, i, br, src);
            if !ok_wm { return false; }
            hdr.gmv[i] = wm;
        }
    }
    return av1_parse_film_grain_params(seq, hdr, refs, br, src);
}

fn av1_check_inter_ref_ids(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    let mask: u32 = (((1 as! u64) << (seq.frame_id_n_bits as! u64)) as! u32) - 1;
    for i in 7 {
        if !hdr.frame_ref_short_signaling { hdr.refidx[i] = av1_br_read_bits(br, src, 3) as! i32; }
        if !seq.frame_id_numbers_present { continue; }
        let d = (av1_br_read_bits(br, src, seq.delta_frame_id_n_bits) as! u32) + 1;
        let exp_id = (hdr.frame_id + mask + 1 - d) & mask;
        let r = hdr.refidx[i];
        guard r >= 0 && r < 8 && refs[r].valid && refs[r].frame_id == exp_id else { return false; }
    }
    return true;
}

fn av1_parse_inter_motion_flags(seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    if !hdr.force_integer_mv { hdr.hp = av1_br_read_bit(br, src) != 0; }
    hdr.subpel_filter_mode = if av1_br_read_bit(br, src) != 0 {
        AV1_FILTER_SWITCHABLE
    } else {
        av1_br_read_bits(br, src, 2) as! i32
    };
    hdr.switchable_motion_mode = av1_br_read_bit(br, src) != 0;
    if !hdr.error_resilient_mode && seq.ref_frame_mvs && seq.order_hint {
        hdr.use_ref_frame_mvs = av1_br_read_bit(br, src) != 0;
    }
}

fn av1_parse_frame_inter_refs(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    hdr.refresh_frame_flags = if hdr.frame_type == AV1_FRAME_SWITCH { 0xff } else { av1_br_read_bits(br, src, 8) as! u32 };
    if hdr.error_resilient_mode && seq.order_hint {
        for _ in 8 { let _ = av1_br_read_bits(br, src, seq.order_hint_n_bits); }
    }
    if seq.order_hint && av1_br_read_bit(br, src) != 0 {
        hdr.frame_ref_short_signaling = true;
        hdr.refidx[0] = av1_br_read_bits(br, src, 3) as! i32;
        hdr.refidx[3] = av1_br_read_bits(br, src, 3) as! i32;
        if !av1_resolve_short_refs(seq, hdr, refs) { return false; }
    }
    if !av1_check_inter_ref_ids(seq, hdr, refs, br, src) { return false; }
    let use_ref = !hdr.error_resilient_mode && hdr.frame_size_override;
    if !av1_parse_frame_size(seq, hdr, refs, br, src, use_ref) { return false; }
    av1_parse_inter_motion_flags(seq, hdr, br, src);
    return !br.overread;
}

fn av1_parse_frame_op_removal(seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    if !seq.dec_model_present || av1_br_read_bit(br, src) == 0 { return; }
    for i in seq.num_operating_points {
        let op = seq.op_points[i];
        if !op.dec_model_present { continue; }
        let in_t = ((op.idc >> (hdr.temporal_id as! u32)) & 1) != 0;
        let in_s = ((op.idc >> ((hdr.spatial_id + 8) as! u32)) & 1) != 0;
        if op.idc == 0 || (in_t && in_s) {
            let _ = av1_br_read_bits(br, src, seq.buf_removal_delay_len);
        }
    }
}

fn av1_parse_show_existing(
    seq:  const Av1SequenceHeader&,
    h:    Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    h.existing_frame_idx = av1_br_read_bits(br, src, 3) as! i32;
    if seq.dec_model_present && !seq.equal_picture_interval {
        let _ = av1_br_read_bits(br, src, seq.frame_pres_delay_len);
    }
    if seq.frame_id_numbers_present {
        h.frame_id = av1_br_read_bits(br, src, seq.frame_id_n_bits) as! u32;
        let idx = h.existing_frame_idx;
        guard idx >= 0 && idx < 8 && refs[idx].valid && refs[idx].frame_id == h.frame_id else { return false; }
    }
    return !br.overread;
}

fn av1_parse_frame_screen_flags(seq: const Av1SequenceHeader&, h: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) {
    h.disable_cdf_update = av1_br_read_bit(br, src) != 0;
    h.allow_screen_content_tools = if seq.screen_content_tools == 2 { av1_br_read_bit(br, src) != 0 } else { seq.screen_content_tools != 0 };
    if h.allow_screen_content_tools {
        h.force_integer_mv = if seq.force_integer_mv == 2 { av1_br_read_bit(br, src) != 0 } else { seq.force_integer_mv != 0 };
    }
    let key_or_intra = h.frame_type == AV1_FRAME_KEY || h.frame_type == AV1_FRAME_INTRA;
    if key_or_intra { h.force_integer_mv = true; }
    if seq.frame_id_numbers_present { h.frame_id = av1_br_read_bits(br, src, seq.frame_id_n_bits) as! u32; }
    if !seq.reduced_still_picture {
        h.frame_size_override = h.frame_type == AV1_FRAME_SWITCH || av1_br_read_bit(br, src) != 0;
    }
    if seq.order_hint { h.frame_offset = av1_br_read_bits(br, src, seq.order_hint_n_bits) as! i32; }
    h.primary_ref_frame = if !h.error_resilient_mode && !key_or_intra { av1_br_read_bits(br, src, 3) as! i32 } else { 7 };
}

fn av1_parse_frame_common_flags(seq: const Av1SequenceHeader&, h: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) -> bool {
    if seq.reduced_still_picture {
        h.frame_type = AV1_FRAME_KEY;
        h.show_frame = true;
    } else {
        h.frame_type = av1_br_read_bits(br, src, 2) as! i32;
        h.show_frame = av1_br_read_bit(br, src) != 0;
    }
    if h.show_frame && seq.dec_model_present && !seq.equal_picture_interval {
        let _ = av1_br_read_bits(br, src, seq.frame_pres_delay_len);
    }
    h.showable_frame = if h.show_frame { h.frame_type != AV1_FRAME_KEY } else { av1_br_read_bit(br, src) != 0 };
    h.error_resilient_mode = (h.frame_type == AV1_FRAME_KEY && h.show_frame) ||
        h.frame_type == AV1_FRAME_SWITCH || seq.reduced_still_picture || av1_br_read_bit(br, src) != 0;
    av1_parse_frame_screen_flags(seq, h, br, src);
    return h.frame_type == AV1_FRAME_KEY || h.frame_type == AV1_FRAME_INTRA;
}

fn av1_parse_frame_key_intra(
    seq:  const Av1SequenceHeader&,
    h:    Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
) -> bool {
    h.refresh_frame_flags = if h.frame_type == AV1_FRAME_KEY && h.show_frame { 0xff } else { av1_br_read_bits(br, src, 8) as! u32 };
    if h.refresh_frame_flags != 0xff && h.error_resilient_mode && seq.order_hint {
        for _ in 8 { let _ = av1_br_read_bits(br, src, seq.order_hint_n_bits); }
    }
    if !av1_parse_frame_size(seq, h, refs, br, src, false) { return false; }
    if h.allow_screen_content_tools && h.width[0] == h.width[1] { h.allow_intrabc = av1_br_read_bit(br, src) != 0; }
    return !br.overread;
}

fn av1_parse_frame_tail(
    seq:          const Av1SequenceHeader&,
    h:            Av1FrameHeader&,
    refs:         const Av1RefMeta[:],
    key_or_intra: bool,
    br:           Av1BitReader&,
    src:          const u8[:],
) -> bool {
    if !key_or_intra { h.switchable_comp_refs = av1_br_read_bit(br, src) != 0; }
    if h.switchable_comp_refs && !key_or_intra && seq.order_hint && !av1_setup_skip_mode(seq, h, refs) { return false; }
    if h.skip_mode_allowed { h.skip_mode_enabled = av1_br_read_bit(br, src) != 0; }
    if !h.error_resilient_mode && !key_or_intra && seq.warped_motion {
        h.warp_motion = av1_br_read_bit(br, src) != 0;
    }
    h.reduced_txtp_set = av1_br_read_bit(br, src) != 0;
    return av1_parse_gmv_and_grain(seq, h, refs, br, src);
}

fn av1_parse_frame_header(
    seq:  const Av1SequenceHeader&,
    hdr:  Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    br:   Av1BitReader&,
    src:  const u8[:],
    tid:  i32,
    sid:  i32,
) -> bool {
    guard seq.valid else { return false; }
    var h = Av1FrameHeader { temporal_id: tid, spatial_id: sid };
    if !seq.reduced_still_picture { h.show_existing_frame = av1_br_read_bit(br, src) != 0; }
    if h.show_existing_frame {
        let ok_se = av1_parse_show_existing(seq, h, refs, br, src);
        hdr = h;
        return ok_se;
    }
    let key_or_intra = av1_parse_frame_common_flags(seq, h, br, src);
    av1_parse_frame_op_removal(seq, h, br, src);
    let ok_refs = if key_or_intra {
        av1_parse_frame_key_intra(seq, h, refs, br, src)
    } else {
        av1_parse_frame_inter_refs(seq, h, refs, br, src)
    };
    if !ok_refs { return false; }
    if !seq.reduced_still_picture && !h.disable_cdf_update {
        h.refresh_context = av1_br_read_bit(br, src) == 0;
    }
    if !av1_parse_tile_info(seq, h, br, src) { return false; }
    av1_parse_quant_params(seq, h, br, src);
    if !av1_parse_seg_params(h, refs, br, src) { return false; }
    if !av1_parse_lf_params(seq, h, refs, br, src) { return false; }
    av1_parse_cdef_params(seq, h, br, src);
    av1_parse_lr_and_txmode(seq, h, br, src);
    if !av1_parse_frame_tail(seq, h, refs, key_or_intra, br, src) { return false; }
    hdr = h;
    return !br.overread;
}

fn av1_parse_tile_group_hdr(hdr: Av1FrameHeader&, br: Av1BitReader&, src: const u8[:]) -> bool {
    let n_tiles = hdr.tiling.cols * hdr.tiling.rows;
    let have_pos = n_tiles > 1 && av1_br_read_bit(br, src) != 0;
    if have_pos {
        let nb = hdr.tiling.log2_cols + hdr.tiling.log2_rows;
        hdr.tile_grp_start = av1_br_read_bits(br, src, nb) as! i32;
        hdr.tile_grp_end = av1_br_read_bits(br, src, nb) as! i32;
    } else {
        hdr.tile_grp_start = 0;
        hdr.tile_grp_end = n_tiles - 1;
    }
    if !av1_br_byte_align(br, src) || br.overread { return false; }
    return hdr.tile_grp_start >= 0 && hdr.tile_grp_end >= hdr.tile_grp_start && hdr.tile_grp_end < n_tiles;
}
