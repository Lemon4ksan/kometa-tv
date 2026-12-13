// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure-Goose video codec and YUV->RGBA8 benchmark suite for `goose-lit profile` and `goose-lit sloc`.
//
// RUN: goose build -O2 --include %prof_hook -o %t.exe %s
// RUN: %t.exe
import std;
import kometa_video from "..";
import mt from "../mt";
import lit from "github.com/Lemon4ksan/goose-lit@v0.1.0";

var g_pkt:      u8[>..]                      = [];
var g_rgba:     u8[>..]                      = [];
var g_h264:     kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_dpb:      kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_h264_ctx: kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_vp8:      kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_vp9:      kometa_video::Vp9Decoder     = kometa_video::Vp9Decoder { .. };
var g_vp9_work: kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_av1:      kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_av1_work: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf:   kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm:   kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr:   kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_frm:      kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

fn hex_nibble(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    if ch >= 'A' && ch <= 'F' { return ch - 'A' + 10; }
    return 0;
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    let pairs = hex.len / 2;
    for i in pairs {
        let p = i * 2;
        guard p >= 0 && p + 1 < hex.len else { break; }
        out.push((hex_nibble(hex[p]) << 4) | hex_nibble(hex[p + 1]));
    }
}

fn frame_sig(f: const kometa_video::VideoFrame&) -> i64 {
    guard f.y_data.len > 0 else { return 0; }
    let y0: i64 = f.y_data[0];
    return f.width + f.height + y0;
}

fn fill_bench_yuv(f: kometa_video::VideoFrame&) {
    guard f.width > 0 && f.height > 0 && f.chroma_width > 0 && f.chroma_height > 0 else { return; }
    for r in f.height {
        let off = r * f.y_stride;
        let end = off + f.width;
        guard off >= 0 && off <= end && end <= f.y_data.len else { break; }
        let row = f.y_data[off..end];
        for c in row.len {
            row[c] = (((r * 7 + c * 13) & 191) + 16) as! u8;
        }
    }
    for r in f.chroma_height {
        let off = r * f.uv_stride;
        let end = off + f.chroma_width;
        guard off >= 0 && off <= end && end <= f.u_data.len && end <= f.v_data.len else { break; }
        let u_row = f.u_data[off..end];
        let v_row = f.v_data[off..end];
        let cw = min(u_row.len, v_row.len);
        for c in cw {
            u_row[c] = (((r * 5 + c * 9) & 127) + 64) as! u8;
            v_row[c] = (((r * 11 + c * 3) & 127) + 64) as! u8;
        }
    }
}

fn load_h264_idr(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "000000016742c00ad9097e5c0440000003004000000c83c489920000000168cb83cb20000001658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9");
    hex_append(pkt, "dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782");
    hex_append(pkt, "d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e");
    hex_append(pkt, "4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202");
    hex_append(pkt, "c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
}

fn load_vp8_kf(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "1013009d012a2000180000470885858885848802020275ba24c1be03f82bfa8dcd85a5fdb0fd3bca09f01fc47f897e0a6f48fe99fe107b80ff01e701fe9bed4dfc07fc97f01ea01f501fe29d603fc07f80fa0dff78fe41f0");
    hex_append(pkt, "03fa67e8277713f01fc12fd9ee98ff4072427d47f1db440ff31fc1efd899e5dc798fd77f157d42fc45ec03fa4ffd87f28bfacf200fe80fb59341d3f59f696824ab565c6cf457b7d88800feffff16f88087550c43f6627c2a");
    hex_append(pkt, "efaa3b8d0eb1b8bf7b2a51ab43c007c19ff8b294bd48a18347cf73661be5c1ec89fad78ce7744a96b1555722ba7ff7c3274cf011fa81f6313b532d3a162370c342deb9fb38018670ca4a7ec766fecb3b9a4d812d76001fda");
    hex_append(pkt, "f10b77ad2f1fddb219c1ee6b0f34f88e3da3e628b2fd90ddd39c288520a1337ffd9f5a500a6eb2eae30295ef7c4fec6bcfbe4c912dcfb7bc424a09bd27b6019db10d52c5d2ddfad5e89610ca3ce431fc76ca2f0656593d34");
    hex_append(pkt, "7f1432edfaca3a3effb25f20bf364c9feec9fa87c5248ea7360bbb07fabb6e35f9407ffd36649d52b62d0c792792251809d361b4f19b9cc3fa32e2746362c528298c0ed83941ae81af343f186eed60f6c43f93ed752bbfa0");
    hex_append(pkt, "4ebbb6069b065dffbd07e5f9e1a1032824da041751007e72ef596fe1767778051767fcac5e5a45defe3b9953db082952c34c2c7f33a18aed029fc7f929c7de17becededea44fcf8351e051a0b5c3d48f68cb1e562f45a2f1");
    hex_append(pkt, "b2b0de7cfb96a15454ea5c12c6a91ffffa8f44528bff4ee57f4c2f8da3f20fae83976530c1c3577f9625cbbf074327f3cca3487dee65e9ef5d7f34f05941102a66fd09ddf48229e83b485946b527876cb9c4e5dcb3009f35");
    hex_append(pkt, "f5097ab50b38e795ff6b2691dc4f5e847105b3eaeb0c237aa7b81ff9d15f92f49d19da91fffa090d0dfc47da6ef000");
}

fn load_vp9_kf(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "824983420001f001f60838241c18420001b03f62f5be9b146917aee89ebf747a61314712f12ccf2de13d4500007ef17e702ba647a9927a51e30e474e60c3ff435efe47121effd367bfd130186d6a8837e9865f528355ac9f4cde539b92564e5289b055d36f88bdf8810e07c65de99cd105689e31439b84c7a506bbc149f0f1eaf9a806598309a4ecdb4755ce1bfe9ac0727ac36c7e1611924ffb98661554926e8b59de2793eeee3b20642bf03db85a6de7a84255e13a82a8b");
    hex_append(pkt, "f168b301bdcaf5cdf1b672c501f183d2802ed05d6f7bf46fbff3cdf56a97aab7f58ff8c87fd4a265401ebeffff2c1172e5ade28eafe5a6dd5c502a165e5002633a3ae8703e36f7def4dff3bfbae9e8c8b5f672112acbf2a229722e14ec121ebfb2708b7b1cd7256809b3719376834393e17656e93cbf7fe54dcd5d8cb5206cf2ec6eb16db5399c4107851983ace9de12e36f9f7d3467d1c0279c4e3f08477c35765518c1477c3d978612a0cd8b73f6fd48fed515090875fd");
    hex_append(pkt, "c48713031f23cfe8ae50777f78de69dbf85b41db0d7a0e25a3dbeb56685d577ad796d17a9f639bed3f470cc6be89d0d0894db8555407ba2bc7e7e1f43d47bd3fc7932c0419354fa2b05038792bc32e830a41264fed63febd4da026f94d6a0ddb4a782956b4768be6b440c27b13b087ad3e02fed8f5792a97cd7d03982767b6a031e144cc184531b21fe8ce50522f59a9c139403053a4653ec61400b0e13319c31d34081052631b51c1bcd3841bc9693444557e15e981b231121e9");
    hex_append(pkt, "4220");
}

fn load_av1_kf(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0d000000f957ffc421590202021432960810030321fef0e6da7f201fd00818041400000000008aa81210290aa8e22e7d67d77c79f451fff8c95ae7165e366bbeb3481626ef379a6f506e7ac70aabdb6c666bbb108ed55a450e14d949b7f0e2fbf79a2f44f81c138ebaa44d494a760dd78a96a812e89390dcfe8fb7e9b4f70617e0f7e8fe824b7a350237153f7f6bbb151406ea2972586faeaa377d839a6441614a27a792958b580920d62bece6e812dda3");
    hex_append(pkt, "0e3a1801d2b5d61a5cf2a20d1c01c7dfbfbdd148f44aa5f2ca36d7fdceb9b900df336771808bacfc9609fa4e5a43466394e626431352c7779eda14f9d7b27e44fa19298b089e2fedf4fd69df42b91bcade03be5972e7294578584b102faa7236e661303a54957a9cd5f8a5c6f4237c09446be37d51ce318755dd6f34541a0293cf7c6764e36ae8c72f1e1e3cfe0e03d8d8bb3b65ad0e111b7d860ed37e1a28ac6000e70f9cd8b0cfb3767d47c598f7bbb9e1e0f2");
    hex_append(pkt, "1ee65009b613cda0c60574eaa2c6c216df0c52fd3aa97ebe6ba854312ead8af27b920065e1e19aa36e8c850f83e1dffd2f225060dce7a1d75be1f934b031ed0d718dae24458f17e03ea05ecd92917098628830eaee75fddd41bd3fd83222343509debd8c2b8c87ed68b379a4e9c7830d1542d1864f24605af594ae9cfad0c8f471469231f9ab9c7ddc8555b6131c5fc5fdd061b0851a04db5c40bff12f46fc805c1b84fc7aa4e04375946ecb7c568a6992565b33");
    hex_append(pkt, "0c9a80f4e15cc1983874f881baa24df12845aa4ab0e910e7f23410f0618901726c699e83651ca7ddb125d46fbfd184bbb6fd97ee4d4a06e71cc9c4afba91178a31730b8f8249249635872148c1c950032218863ed6cca0e4e9a2decf3aed512eff82936fa2fb19072e325e29034d67b0d09d01c82dc7c4e7e86667faa43e49bef4c30c020c109d20d8f42d873ef7b1b53b5963add94c9093b985ce1f3d4049e1762baa3c19b3d12abb9645bf7452c1bcce6ffa0f");
    hex_append(pkt, "e9b180681cca9bb41829b20b4c13489e00105bc537cf9c2f6d5a6de5ff0bb3da5d0dca1d5676542164937fdb753c833129ecd7f68aa6d6a17ebb836bdc639d144c224a7ba509997284a8aa226c23ee066d436ccb42bc0390e19dcf5ffe1b1a93055cb8e0bc2185a148f8631eaa6a1797ea2e9b62f9cd005d17ea27b78f4b03f0fc31b4d960a61f52f128f0c1f8ec456f79014c0b8c58606ccb67d919bb052e1012ab3b63f7304ca29eaa4f17639d1e8c0cc0cb16");
    hex_append(pkt, "72e6a3504284ecf48efeed9ed81dbcb02da80a2d2dc73e672c03e857f6e1c46d3f811a4316bc339a87bd889d21d747db520b8f0d5bd7bf5fffb566716059234d520f0fa6f7bce733b510e8b92f3679321723524d2d1cf70f2f9ee47abe46876530b3c982c22084bdab23c7438c8524dfcb349d916ace1d9b1155d2301d11bf20befd4ee0884c3bb3a7c5b59b483c96b78556bbf95efa6d4e4b0cb6a39cf744c88d05c16dee48");
}

fn bench_h264_decode(suite: lit::BenchSuite&) {
    lit::bench(suite, "h264_decode") { b =>
        load_h264_idr(g_pkt);
        kometa_video::h264_init(g_h264, g_dpb);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_pkt.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            var got = false;
            assert(kometa_video::ok(kometa_video::h264_decode_packet(
                g_h264, g_dpb, g_h264_ctx, g_pkt[..], g_frm, got,
            )));
            assert(got);
            checksum += frame_sig(g_frm);
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn bench_vp8_decode(suite: lit::BenchSuite&) {
    lit::bench(suite, "vp8_decode") { b =>
        load_vp8_kf(g_pkt);
        kometa_video::vp8_init(g_vp8);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_pkt.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(kometa_video::vp8_decode_frame(g_vp8, g_pkt[..], g_frm)));
            assert(g_vp8.last_shown);
            checksum += frame_sig(g_frm);
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn bench_vp9_decode(suite: lit::BenchSuite&) {
    lit::bench(suite, "vp9_decode") { b =>
        load_vp9_kf(g_pkt);
        kometa_video::vp9_init(g_vp9, g_vp9_work);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_pkt.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(kometa_video::vp9_decode_packet(g_vp9, g_vp9_work, g_pkt[..], g_frm)));
            assert(g_vp9.last_shown);
            checksum += frame_sig(g_frm);
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn load_av1_10bit(pkt: u8[>..]&) {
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

fn bench_av1_decode(suite: lit::BenchSuite&) {
    lit::bench(suite, "av1_decode") { b =>
        load_av1_kf(g_pkt);
        kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_pkt.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(kometa_video::av1_decode_packet(
                g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, g_pkt[..], g_frm,
            )));
            assert(g_av1.last_shown);
            checksum += frame_sig(g_frm);
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn bench_av1_decode_10bit(suite: lit::BenchSuite&) {
    lit::bench(suite, "av1_decode_10bit") { b =>
        load_av1_10bit(g_pkt);
        kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_pkt.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(kometa_video::av1_decode_packet(
                g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, g_pkt[..], g_frm,
            )));
            assert(g_av1.last_shown);
            checksum += frame_sig(g_frm);
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn bench_to_rgba8(suite: lit::BenchSuite&) {
    lit::bench(suite, "to_rgba8") { b =>
        let w: i64 = 128;
        let h: i64 = 96;
        assert(kometa_video::ok(kometa_video::alloc_frame(
            g_frm, w, h, kometa_video::PixelFormat.Yuv420p,
            kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
        )));
        fill_bench_yuv(g_frm);
        g_rgba.resize(w * h * 4, 0);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_rgba.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(g_frm.to_rgba8(g_rgba[..])));
            guard g_rgba.len > 0 else { break; }
            let r0: i64 = g_rgba[0];
            checksum += r0 + 1;
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn bench_to_rgba8_10bit(suite: lit::BenchSuite&) {
    lit::bench(suite, "to_rgba8_10bit") { b =>
        let w: i64 = 128;
        let h: i64 = 96;
        assert(kometa_video::ok(kometa_video::alloc_frame(
            g_frm, w, h, kometa_video::PixelFormat.Yuv420p10le,
            kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
        )));
        for i in g_frm.y_data.len { g_frm.y_data[i] = ((i * 17) & 255) as! u8; }
        for i in g_frm.u_data.len { g_frm.u_data[i] = ((i * 13) & 255) as! u8; }
        for i in g_frm.v_data.len { g_frm.v_data[i] = ((i * 29) & 255) as! u8; }
        g_rgba.resize(w * h * 4, 0);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_rgba.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(g_frm.to_rgba8(g_rgba[..])));
            guard g_rgba.len > 0 else { break; }
            let r0: i64 = g_rgba[0];
            checksum += r0 + 1;
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn load_av1_tile8(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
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
        return;
    }
    hex_append(pkt, "120032c7033201e0400000036826002084521405650000dfdd3aed39a183e138fa53e746e2334b8a7d2d4275e0f509e787dfb17025c5a579e6eb3bdfee0381651a4820dca8193e34c31ea3c6fb61343f589fd5c7ab2176a048f8");
    hex_append(pkt, "add02155f84c427b017e361cbbfd9fd982a77739ef930a8f9e7abc5a9aede7c5658eb571ee6d2e223ffe9a54535d14272be2cf8817b4b5693265ca7688739b3331045a187081f0714f002dcdc3eebf660e87e9e6853e03a4ce13");
    hex_append(pkt, "13086e2859d43f327b757da13341747f00b852052c7baaf34b7113bfc18e24d59cbed7836ff946d6c994a0b2e02710799b8647250d9d30aff4651c39b90f15ca46f31e8e9cdb317e8c3e9a328aebb0f92e7f38ae52f5b97c1b19");
    hex_append(pkt, "3ff0e3e1d09a7ccf2c3277eafcbad8320150e96eb6248838e1184bcc40305c34a7a877befd98280651ee6e98f94353a93f2590b4b4ec7835f22b34efc2f00b6206a9ac194513b8d5f893b9a62f86165fa705bcb4661e55a005f8");
    hex_append(pkt, "11dabf213bf0e2880991d98fd17783b2700efb9e04137c36c93c7fa5f320b591939ef5eb9d1c9f7b6b1bf8051fae18ade2d8c995442be888ac4aae8777bc4f6d5e434cda98a6ff92ea39cb24883e3fe12218a7d17a61f8e8758f");
    hex_append(pkt, "e91b883a50a4b096c454");
}

fn bench_av1_mt_decode(suite: lit::BenchSuite&) {
    lit::bench(suite, "av1_mt_decode_4w") { b =>
        var p0: u8[>..] = [];
        var p1: u8[>..] = [];
        load_av1_tile8(0, p0);
        load_av1_tile8(1, p1);
        kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
        var pool = kometa_av1_mt::Av1MtPool {};
        kometa_av1_mt::av1_mt_init(pool, 4);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, p0.len + p1.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(kometa_av1_mt::av1_mt_decode_packet(
                pool, g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, p0[..], g_frm,
            )));
            checksum += frame_sig(g_frm);
            assert(kometa_video::ok(kometa_av1_mt::av1_mt_decode_packet(
                pool, g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, p1[..], g_frm,
            )));
            checksum += frame_sig(g_frm);
        }
        lit::bench_stop_timer(b);
        kometa_av1_mt::av1_mt_shutdown(pool);
        assert(checksum > 0);
    };
}

fn bench_to_rgba8_1080p(suite: lit::BenchSuite&) {
    lit::bench(suite, "to_rgba8_1080p") { b =>
        let w: i64 = 1920;
        let h: i64 = 1080;
        assert(kometa_video::ok(kometa_video::alloc_frame(
            g_frm, w, h, kometa_video::PixelFormat.Yuv420p,
            kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
        )));
        fill_bench_yuv(g_frm);
        g_rgba.resize(w * h * 4, 0);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_rgba.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(g_frm.to_rgba8(g_rgba[..])));
            guard g_rgba.len > 0 else { break; }
            let r0: i64 = g_rgba[0];
            checksum += r0 + 1;
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn bench_to_rgba8_1080p_10bit(suite: lit::BenchSuite&) {
    lit::bench(suite, "to_rgba8_1080p_10bit") { b =>
        let w: i64 = 1920;
        let h: i64 = 1080;
        assert(kometa_video::ok(kometa_video::alloc_frame(
            g_frm, w, h, kometa_video::PixelFormat.Yuv420p10le,
            kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
        )));
        for i in g_frm.y_data.len { g_frm.y_data[i] = ((i * 17) & 255) as! u8; }
        for i in g_frm.u_data.len { g_frm.u_data[i] = ((i * 13) & 255) as! u8; }
        for i in g_frm.v_data.len { g_frm.v_data[i] = ((i * 29) & 255) as! u8; }
        g_rgba.resize(w * h * 4, 0);
        var checksum: i64 = 0;
        lit::bench_set_bytes(b, g_rgba.len);
        lit::bench_reset_timer(b);
        for _ in b.n {
            assert(kometa_video::ok(g_frm.to_rgba8(g_rgba[..])));
            guard g_rgba.len > 0 else { break; }
            let r0: i64 = g_rgba[0];
            checksum += r0 + 1;
        }
        lit::bench_stop_timer(b);
        assert(checksum > 0);
    };
}

fn main() {
    var suite = lit::new_bench_suite("kometa-tv Codec & YUV->RGBA8 Suite", 25);
    bench_h264_decode(suite);
    bench_vp8_decode(suite);
    bench_vp9_decode(suite);
    bench_av1_decode(suite);
    bench_av1_decode_10bit(suite);
    bench_av1_mt_decode(suite);
    bench_to_rgba8(suite);
    bench_to_rgba8_10bit(suite);
    bench_to_rgba8_1080p(suite);
    bench_to_rgba8_1080p_10bit(suite);
    lit::finish_bench_suite(suite);
}
