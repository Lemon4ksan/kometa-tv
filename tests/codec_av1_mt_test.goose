// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 mt tests ok

import std;
import kometa_video from "..";
import mt from "../mt";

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

fn load_tile8_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0b00000003bdfcf9b5f2008032a50814003431a0c20825214dc10574004b02d9918eb91f47290128cf47ae2cab73621c96b4244347fccd6f559ed2fc140448313631aa12859e2c214db8b143fcd6c4d32ae4ec4e74815d");
    hex_append(pkt, "448a8e33e1e98a2b3cc7931931b2898ea33c6774d8b316e68d9a94781124bd73bf9ae55020af2a069dd2a134a755415fffd08c54cfcdeb42ef4d332f266cf295f5b38b63eaf561572133dfecb71a57dd6fb30a53b17f4d2e3ed2");
    hex_append(pkt, "a3240fb6504781d37de0fc35954f3a0eb14d631eac90d3ed29f75970b42cd12410225bbec8bdb7b341a8d71b941235c7da2f0d2beea3f9ba73b8eca741e4b076d316a1a152a79700db9df50450ef2386a41d4d5c58424045adfa");
    hex_append(pkt, "5fde0151788361b4bd731fa4fdb02b9dbc44464780480a44b9c455045371fef3ca217ecfbb34556e923a3802e8c401d30cfa2037675cd5312aed712a800296c706f96aef1ffe798140e62f90a21e2518b9c1929cace63e545f9a");
    hex_append(pkt, "ed46e50c0e795af0762ff01b9d60523a1da9bd599b69a6d13dbd970a56bc2db2d4b7a361f2fb907d66c8bb9b14d30956255f423706e8822643b5b8c8cd847be24dbdaba71555c6f1ec35c3152b03a643493193375cd07d85a996");
    hex_append(pkt, "85489cf7b7e62a6b0d7df2e707084d066d7caefa8ec706ae57949e42d6fda36d1cddbbb0528c400a4dbdd46af64e8be73ccaaea5f0a5621cbf1c241e2466330d50aacd66c3ac391f76c749d5937bad6d87b9e0ff4d647e167de9");
    hex_append(pkt, "5e1c56034a62ff29a9109dbbdda2c07b4b6231917307ba54322e931d5a030b148dd76b0dd079882c07662f46362ca76bca6ca07f42b1daad9a9cd5fb6f095475605dabb4fe96bdada61d22f750ff4aaf0f844d01c11ac034c09d");
    hex_append(pkt, "254b5e67c2e30d025e1013d8cabc91ae95814b89ad7953edddeb5bee38860a57051306fbc2ecd5ed52bd37ac0ad2f3a1294c94f9a613ff079d6faf3f9a3dfd6447fb03f5cf61c459caf25cb6320ed4e55eaf4c75de1c5063d4f6");
    hex_append(pkt, "8d8d6edb006beca60335dd4f131adb6387f43d608eae5daa8d85140f7c31dfedabf94f8acc3ff6d0e8646b617ff386558a9f3a41eeeb9cc99227c72634f11a266e7ad6640175240e9562bf7d633ee4c3dfbf977acb43a1fe5654");
    hex_append(pkt, "c0362f6955ad62a0bede1aabd57e449ec527529c78c9452c3bbecf82812344148984c7ef8e0b2d11e0487e62cb47a2e0d777ea4658c9acd8227e06f97f65d7cee591ff652065631512d4e870d7f4e2c07a9457b676c9e94f2d5d");
    hex_append(pkt, "e8125d7e8c0dad13698a48bf69c3189513c320b12fa3e7a12275055f6461aebf413dda3a9eccfd79027e4636a397305bec209a2f3964abec59b84200dcaf9a39fe2f266dd0dbfe672c36104d093a45ed09c7866303fd33c41efc");
    hex_append(pkt, "608a75ecee634bd1ccee89d2c201428ab22088d6ffd4d56c5e4c7e5b1b476b8a6344f6b1a0c735d5b5db67d683b6a08a34ee1328c0b8b530ba9c58813d898fe15155e4158c4cab6aa8026342cc92c0864bfe71c33d73025210");
}

fn load_tile8_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032c7033201e0400000036826002084521405650000dfdd3aed39a183e138fa53e746e2334b8a7d2d4275e0f509e787dfb17025c5a579e6eb3bdfee0381651a4820dca8193e34c31ea3c6fb61343f589fd5c7ab2176a048f8");
    hex_append(pkt, "add02155f84c427b017e361cbbfd9fd982a77739ef930a8f9e7abc5a9aede7c5658eb571ee6d2e223ffe9a54535d14272be2cf8817b4b5693265ca7688739b3331045a187081f0714f002dcdc3eebf660e87e9e6853e03a4ce13");
    hex_append(pkt, "13086e2859d43f327b757da13341747f00b852052c7baaf34b7113bfc18e24d59cbed7836ff946d6c994a0b2e02710799b8647250d9d30aff4651c39b90f15ca46f31e8e9cdb317e8c3e9a328aebb0f92e7f38ae52f5b97c1b19");
    hex_append(pkt, "3ff0e3e1d09a7ccf2c3277eafcbad8320150e96eb6248838e1184bcc40305c34a7a877befd98280651ee6e98f94353a93f2590b4b4ec7835f22b34efc2f00b6206a9ac194513b8d5f893b9a62f86165fa705bcb4661e55a005f8");
    hex_append(pkt, "11dabf213bf0e2880991d98fd17783b2700efb9e04137c36c93c7fa5f320b591939ef5eb9d1c9f7b6b1bf8051fae18ade2d8c995442be888ac4aae8777bc4f6d5e434cda98a6ff92ea39cb24883e3fe12218a7d17a61f8e8758f");
    hex_append(pkt, "e91b883a50a4b096c454");
}

fn load_tile10_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0a00000003b5fff36be50132920e14003449c0082081100414006503dd350063ffc458623046b8d2e29914cb20f15adace446fbf37ed892c52bfc5cea7f4900acc39f99fd90c7aa9b5c9336ff7a224cbb34d38461f5b30");
    hex_append(pkt, "b7cf90eb496812c90e01ac479b61df1f880bb5d0fba7d4aa32604f328cc4b5fb4b655fc4534bc5b26a9ac64dcff571687ca67d84731afb978b8c063ca2fb6f4ffbad72f5969bd6dc3358ce46b2e7fcca024f29a088d6568d2a91");
    hex_append(pkt, "e108ee669fbe1aa56fd6b0f8c375e3ea60b04b527a1418541a04acce4f06cccdf6ae5530713a8ede30e596e1a4f4272f2357c82024a56a6924dd8902e6d99281b8cdd5545c5526653cbdef310374e4c28dae1682e220fab248a9");
    hex_append(pkt, "ee8ac5d9c4b9fd4ff3d920198979122631da6cbb2dcfed47c08b55b46ac6d80cd40516e57468cfeb70a4c1c029618b5209f842542116a7640378c3370496eadc079b9197813eb39c3dee6a03fbf4ce855ae2d4959b6efc31b1b8");
    hex_append(pkt, "6f6ef39cec460a95cffecbf980a63e0318f61bd23e667d148df6b279821399b78d1ec42609e7c41e3a5f45d83cfeff941fff39b8fdbfdab8d96807d6116ffa849c1b52233eb83ccbe0976a1720644ca129875a917e8e3a33ff97");
    hex_append(pkt, "68f695c10d32e27844e99b23349f67f46ebff87796614d5391ff9e610243b3a57ed39351ca082b8c5213e7df3624d02e8eed864319867818928430fe7d75956d2610f6d57855de5135c9e36a0c3c2e9edd3ab172db45eda695e1");
    hex_append(pkt, "9e3fafba57a04f037d7fe8a9f449da74cceacaf947a9f9fc10c2fcb8fa9eced82d3fbe0b13b79f3412b68adec51efcd675d0ce77a6d51ea7d9354d1fd60adc54d5c280c3ecf18493be479847b0d5953faf596d6806991c00fd41");
    hex_append(pkt, "04b99ceed5de0c20ef1dca9bfb7ca7119a415068a3412b99f833fa8352ad10d9cffb04121059054aedc22583b5b5a03aed9bf7d4ec044e13cdc48bd82ce8298c450ac520a84e8c7a36f4287d26fbf7544fb9817da56aec0d0768");
    hex_append(pkt, "09039dcc56bdf5bbb653c0a07586d3c378dbe172a44547b7a192cbfe2072dcffa31cd274c10be0f9363f0e4aa2cef88136fdca0ff11b6e6db39234e67789462ca44dddc760ea56deb96cf7580eb152e8f3355c748869ff864851");
    hex_append(pkt, "48ee65bb483f0fbff0476a0e927e832aef2f9ad61b80912d81b3d52a9137d8a2bce209efdf2517ce2659a2470a5b46a351a8d46a337a7720d70955870f3f06bab73f9b8e1b73055462d1583387e3ec725d05a49db31f661a9e56");
    hex_append(pkt, "d4bc00b868a84f192560ec88b18a4c2c9290e0046226d81aaeddd153e829a9a8b3bc2531b0f491fc46802926b4dab9086b4090e1c5b4ab9a37c5f4b84e8e68487f960e7e4cb74f10c8f24fda8a5e3edcf5a1082134d8645f7a0a");
    hex_append(pkt, "7e5bc73bdec79e06b9bd15aea75aa1d0fe968cde71539af7bbf31c9a232ec11932682ad3172d47407fd5b7702a1812fc1c48b9867a1e847cfccaa6a25cf649b58752419412778eb3c97222e34bb722778d25754641762ac3b9fa");
    hex_append(pkt, "accb663d6383e35e48e4a53cb200b44cfea897c6d19ee4e2cc5996e276da0610286c191730f9d9e956e48abdeba5b2fb5ffeb428326b3e32a06635ed3c6ef756d02d80542469ae3ff3957f2199ea33efef9fffe1bb26c209f887");
    hex_append(pkt, "362af4a3fcd52939f0de8ede32984f6fc3f143933f2d2a7e157c59bfef05884c809351dd7a43712c246f3c0a2797b1522254594164a220e5c460353ec23f736d8b08b300d6b5e2be0e45f55676c684a996f1f0449a46d9b72de9");
    hex_append(pkt, "6148d5fdc279671a59e813dfbcd7fe6218470e1fbec8f938eccc4b9c974c92c7ad5ab57adcd3df4a1321c929c86a6354cb0605b27e397ee33279a2ba7861c0fd8042c2fdc6d210f72ec5202e60df80f571a0c00e8cc28eeaacf7");
    hex_append(pkt, "f7831132313e7dfa7ad2ed8ddad6b7828952405df24a14126027869954ab77044ab54a4bf6a695bdfe51b907a4bdba2b60de1e3b5a84c71b0f4ce11c9f7c0c21aa95fd8368f6ca69c4db9bc5769f82642c3aa4f6f2f96f75a205");
    hex_append(pkt, "3e323690e758bed1a7310fc8bc7bf201f15b973450544e6010a10311b4d71f843477643051d0eb3dcde0182012e1dc07872373536b457efb2fc5e5b90a76f42c16673ef18dde0c1c4873c8f482dd1f9dbfbcfbf464a9138ad4a2");
    hex_append(pkt, "caeb91c691025e65ea7e78e6523398f14faf01a06d99eefe65057d4c3d08285b82b302140639ea94c30c9494c566a5bc01dac2add46ac710ad5740d9a3d165641383ff371fab38035a395edde1c8d577ecd640f52eacd558db3c");
    hex_append(pkt, "985b66ccbcdccb9bcf70253ead0099dd9dabc34178844fac5ecfdedc029a62c37dbb97cdc81a8fea27925d21f5ddef40fd0ffe3442dbf7e53f0b7fdd15fd4044d8c608f9306b173d952a51ecd9f1f5b36e66cf3eb711d7213dae");
    hex_append(pkt, "cf0095f70014f0ad77e207819b6ebf5ab3f024ef12453ffbeeeec262d6febb7be32153cbe7f09db4f9442eaa74936bc38e9b55f1df8eada9b521e6210d174442789a216efe6b347268445b44cb286a8649df64fed3c85e3d5761");
    hex_append(pkt, "d142ee8bcd4068c0f66372fefe59b45670814af5ee489588daa085");
}

fn load_tile10_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032fc043201e0400000236eb48030c31225000baea00000e600dd53d7900bd06cf164ddc50210e6e22821eb7d6831e1d425ff827be574d969385ed571620d28567274c51a1151e9ef91641c9680ce37da8a3642e86ebe73b5");
    hex_append(pkt, "8f6bae04ad04582a8ded3d0217c4d5929cb86e995a07b170d8bff68aa3a3c782eadeb44e42fcbd80468419c8cb7081641887e005f565efa2879d80af756d05a8dbe685bf218c3525eb66077dc45293b651f684bd3442f72eae27");
    hex_append(pkt, "260e168f1c0809fd45d7b565e5f941ae027555e965e62f1782306a2a35d41cef9a5335886c36b6f82c11923ac8756c7bfb90f7a75a20ac0c385eabdfb22adaf10bd4ab26a1b3865594f348d49c201100dd6df91d9034819f5aed");
    hex_append(pkt, "f5e5a666f477d33c6100d00e1647113d3ed6b03e61602e32103cdbfd9f246bccbf3776aac1e636ccc221331b66db0ef7d834489bfe4989adea4d916b340628f2ca4a11ded147063707c7482e350887e23d0c4d265081a39b4072");
    hex_append(pkt, "ffb2b94d1031ed4531f616849c06bbf93760dd6df47dc17d23ffb4e807effbd4757cca35465179e593b1bae6ab7835ee0353caa0f34cf6844751013469358d32fe8055694536c4a409fafd504ff1000d72b54a002dd50e41e9bc");
    hex_append(pkt, "201d531fdea1d8ab5de088c4baa23f4eade8a621a3c475c26eda68c230e9c9d670b8011fbd54f7335c26214f0a4d7c38fb7c2538b70345e70cfd80e239d54dbda95ebeb0ab6c86c12828b298bea2875e76f0379f6e7b93ced994");
    hex_append(pkt, "91b130a8e47e9623f2fc2ddee0f215d414b865236c9836312a8b3c151618f0a594c39ac51816f4aaaead55cae85aca8f4a6a62a29f7ae39a9d02c22cdbebade292e79f7edfa631fb6ee1d602a6e2b15adf8b45e3755a29caca9d");
    hex_append(pkt, "2e9681eda1e50ff753589e");
}

fn frames_equal(a: const kometa_video::VideoFrame&, b: const kometa_video::VideoFrame&) -> bool {
    if a.width != b.width || a.height != b.height || a.format != b.format || a.bit_depth != b.bit_depth { return false; }
    let pb: i64 = if a.bit_depth > 8 { 2 } else { 1 };
    let row_bytes = a.width * pb;
    for r in 0..a.height {
        let ay = r * a.y_stride;
        let by = r * b.y_stride;
        for c in 0..row_bytes {
            if a.y_data[ay + c] != b.y_data[by + c] { return false; }
        }
    }
    let ch = a.chroma_height;
    let cw_bytes = a.chroma_width * pb;
    for r in 0..ch {
        let au = r * a.uv_stride;
        let bu = r * b.uv_stride;
        for c in 0..cw_bytes {
            if a.u_data[au + c] != b.u_data[bu + c] { return false; }
            if a.v_data[au + c] != b.v_data[bu + c] { return false; }
        }
    }
    return true;
}

var g_sdec: kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_swrk: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_srf:  kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_swm:  kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_slr:  kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_sfrm: kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

var g_mdec: kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_mwrk: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_mrf:  kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_mwm:  kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_mlr:  kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_mfrm: kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

fn check_mt_pair(n_workers: i64, p0: const u8[:], p1: const u8[:], exp_w: i64, exp_h: i64, exp_bd: i32) {
    kometa_video::av1_init(g_sdec, g_swrk, g_srf, g_swm, g_slr);
    kometa_video::av1_init(g_mdec, g_mwrk, g_mrf, g_mwm, g_mlr);
    var pool = kometa_av1_mt::Av1MtPool {};
    kometa_av1_mt::av1_mt_init(pool, n_workers);

    assert(kometa_video::av1_decode_packet(g_sdec, g_swrk, g_srf, g_swm, g_slr, p0, g_sfrm) == kometa_video::VideoError.Ok);
    assert(kometa_av1_mt::av1_mt_decode_packet(pool, g_mdec, g_mwrk, g_mrf, g_mwm, g_mlr, p0, g_mfrm) == kometa_video::VideoError.Ok);
    assert(g_sfrm.width == exp_w && g_sfrm.height == exp_h && g_sfrm.bit_depth == exp_bd);
    assert(frames_equal(g_sfrm, g_mfrm));

    assert(kometa_video::av1_decode_packet(g_sdec, g_swrk, g_srf, g_swm, g_slr, p1, g_sfrm) == kometa_video::VideoError.Ok);
    assert(kometa_av1_mt::av1_mt_decode_packet(pool, g_mdec, g_mwrk, g_mrf, g_mwm, g_mlr, p1, g_mfrm) == kometa_video::VideoError.Ok);
    assert(frames_equal(g_sfrm, g_mfrm));

    kometa_av1_mt::av1_mt_shutdown(pool);
    assert(pool.num_workers == 0);
}

fn main() {
    var p8_0:  u8[>..] = [];
    var p8_1:  u8[>..] = [];
    var p10_0: u8[>..] = [];
    var p10_1: u8[>..] = [];
    load_tile8_0(p8_0);
    load_tile8_1(p8_1);
    load_tile10_0(p10_0);
    load_tile10_1(p10_1);

    // Worker counts: 1 (inline fallback), 2, and 4 across 8-bit & 10-bit multi-tile streams
    check_mt_pair(1, p8_0[..], p8_1[..], 192, 160, 8);
    check_mt_pair(2, p8_0[..], p8_1[..], 192, 160, 8);
    check_mt_pair(4, p8_0[..], p8_1[..], 192, 160, 8);
    check_mt_pair(1, p10_0[..], p10_1[..], 192, 128, 10);
    check_mt_pair(4, p10_0[..], p10_1[..], 192, 128, 10);

    var empty_pool = kometa_av1_mt::Av1MtPool {};
    const EMPTY: u8[0] = [];
    assert(kometa_av1_mt::av1_mt_decode_packet(empty_pool, g_mdec, g_mwrk, g_mrf, g_mwm, g_mlr, EMPTY[..], g_mfrm) == kometa_video::VideoError.CorruptedBitstream);
    print("codec av1 mt tests ok\n");
}
