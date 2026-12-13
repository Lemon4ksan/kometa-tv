// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 tests ok

import kometa_video from "..";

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

fn crc32_update(crc: u32, data: const u8[:], stride: i64, w: i64, h: i64) -> u32 {
    var c = crc;
    for r in h {
        let off = r * stride;
        for col in w {
            let b: u32 = data[off + col];
            c ^= b;
            for _ in 8 {
                let mask: u32 = if (c & 1) != 0 { 0xEDB88320 } else { 0 };
                c = (c >> 1) ^ mask;
            }
        }
    }
    return c;
}

fn frame_yuv_crc32(f: const kometa_video::VideoFrame&) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    crc = crc32_update(crc, f.y_data[..], f.y_stride, f.width, f.height);
    if f.format != kometa_video::PixelFormat.Gray8 {
        crc = crc32_update(crc, f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
        crc = crc32_update(crc, f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
    }
    return ~crc;
}

fn load_gop_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0b02000005157ffc4af9004032ee0b10009782020810403e00da6aa2c0b00d7034fab4129d3c82d26191ef24dd6da3f3244587d07035593dd3093e54a089de747d407fb31584727efac59ea01d789b2ef763e4b72fa412");
    hex_append(pkt, "0708ea75d40e7c63d7f11943a57a1d21c85071f7efe4ba2db66ed95248bd1035055540119e44db6abec760fd6c779a4f4be6c28d14f161b061d41ed56750e66fcf250e133666f2f0313134c41c8121389df1a71b73220465a667");
    hex_append(pkt, "fe3c1408ec6d8cf6364561530745c536009253083f7f207b24ed6264babc963340d32a806191766daf5f03414e398fb83d22828c3c8baeb1073378b6caf475db381d3314a2d4b4138fb2377ca113a3e821e11f1857cd80040938");
    hex_append(pkt, "004491c0106c3523297ac999696e9f86412c33e860b375fbf1b6cf9a4f0b58df4003f391494216e233dce5917264281b02e9608dc10766d0e02b5f517c60cc5d386bd5e3fac69570f228c82316b4052a9fb75e3f7fcfe41b15dc");
    hex_append(pkt, "fc234c99356b4b5779e81b57a3614f4fffadf454fbb21f225f80ed06fefe1ad0c39303d6534a41404eecd3e6145a4a6227d44a5102e880c22e73b12a6c8ee07bc36c0f1db720757fc5521ab3b85118675102dee5e69736d3557e");
    hex_append(pkt, "f33dccf4217afa0d6df2a2226415092c8591cd88cdc19d7ee02f9c78f332936bffaee6dac7a4d13dfa3d383da7af143b2daf087f46d433514789b1ddc6281d6ee3cbb6f1d5f3ff678b60519c6719d950b7cbdb10ce82c7e77818");
    hex_append(pkt, "25a9085871633173ad582f9728d142c9c2ee397fdb871aa169cbab504f8c87d07276b190eb7070204d0f3c7f8a84fd1a494d2904477a6b93cfa65e99c1b5ad02230bd98431a72f6d556fd362dee21c9b3bbd62fb325c2ff4a651");
    hex_append(pkt, "1beeb246b7cd52e872b734c692afcd8561b8f0fb9b631c7ffafa65659a23c410e3ef4a839ff3be539738f7119b1bf203ae87b49897be2f2b89ba7a249994c7d0d7cf07fd7ec42b93a4fd1ecd5ba3fdbee2f5ea49285347554167");
    hex_append(pkt, "92439e999fdcd82f7bb69c77d2200e1968ada685fcea74ceab999de17100ca4a23fc62955104d785363c82a94eed83198081e6da915207b1cfe04546e7cae44112622eb07860149ec8113ea3324a5406d3bd99907468d6829219");
    hex_append(pkt, "06ffcb7b5f1d8e3fbbe17911f024352cea963cf55b4f902ae157877e962d712c0f47f6b8131f620e81dcc4ac830a84b47d274ef423285178699eca770c1113e8e3ed31e662f23d5e262afcaa3e47847a09d564228adaa6f63626");
    hex_append(pkt, "80c975d81c0300e2d5bab3bebe5daf5da49452244cd9b805ef3927a47c171d8c81107576dbeb9248d5d897854bed9bc2fa7238a412b99a28213922e7bd641ff021211dfeb5501506456b9ef0c86780f9f946d6c1af54f06ff4b6");
    hex_append(pkt, "e0d9be89efb8252dd0e277b1ab5dfeb043923b2aebba689e8780466c179443c679aaf3892c0c4e2931b16ac7be4e0c224755fafcd780316087c063dbc44a443af3137bb2e3509c8773eb3712c2d058de16693b420b4326a48923");
    hex_append(pkt, "2075b30f92f19fbdad3768766d0b964c9f077eea86cfb459b211370537b5ded3e9be254973317226fb7a1a2ecafb0701572a8d658c687fb03fc19de82af77028244f23344c710f937f0cda773a1a8b695d85393a77c6612529c0");
    hex_append(pkt, "b2d9afaaa4b0f9a48dac460ac101f3e13057a6d92fb11dcddac19aa6d0b234e80476e6cb88b5fc4208bce019bc469d5ea6b8cc93003a64d28582878202af1ccfef1b17a426535ab3b44d4906030f6454a76e36de4b6240f2b4d3");
    hex_append(pkt, "15a21c270719b2b98d2b3763495dc9a34523c28af5d7a353f774c9eb1468f288f9b3d1a0dbed26fea48dce2d2c35671129365826f03cf06ace8459587f03222681cff27f9776f23c69cf2addcc9cb51aebe59e3518a125d2699b");
    hex_append(pkt, "11cd0b2e7d60d53c4903d4eac611990b8f56b21194ab24ee872268a85d0a5ad5c69d73879b40795981a6c48c0105a46b9c8b4f2654979aaae945f6c367d3869a4f610a3740cd7aef035c06bbf10f2278b4280ca3925ad4a30427");
    hex_append(pkt, "418ee24726e06024fcedddf07b7ccc0c7f6923c047cb4afd91663a6f27d280ca0e1a83e4a89ae960f22c578f82fc98032bb41b981a673f4c820521508c4b8696a50e25e3eece7c23a27eab58923ad7940605804722d386e79701");
    hex_append(pkt, "8ac9737c98b6");
}

fn load_gop_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032bb0328040040000035670051420813ef1000d6873e9de58485641ca74a71bb8fd2c372d6e87cdfe05ede202e85fc871c2d7f194416759c284fc986eff5856c64913f37b82b522fc1b5ea0f796d73e2065de49a4fb32b06");
    hex_append(pkt, "91c1ad98eefbd3644ac705bfde5e27751e1c8d140ed7f4915beaafc3a761153268f958f3b2c92748fb0f75f08deaeeb124bbb7e5d9f8366a60227cf30ef044c305d52ce027053cc9543146d64933cdafc36efd00d4b1b48d54be");
    hex_append(pkt, "ba1378e0c036ca927ae279fa9bddb8365025a848d3b0cc47f53752d950e436107cc535b5e9cfc79d8e735306006a6b424ae4badc675bbf8ab5ad01bbfd90d70ac147d2cb988c20d72cebf2ff07c3a2bfcc0fe45935ce3e389ba8");
    hex_append(pkt, "adec22a95a87d7c80931b5e09fb7f24450064cc5159b68400531e6a066e8705a6330f50796ca683b5e945f631c8e8eff3c911cc0106069f4505d2927e6ded9c9d9095b657aea7fedc52079bf30c220f3c65c46776132411a498a");
    hex_append(pkt, "268a5b6600242f974df8a4d65c5b4d61cffe273792d934c42652e27f93909d2fca4de6cb57fa88d264f85a2355ac9e190ad58f9f77898dbfe7cd2c209f2bb3c8b0c541e8e4414283096ebe71cd77a924b61cc9899b3a9f903283");
    hex_append(pkt, "02280202000024b57a0000013e798000d9541c2ac522cf2e2109c4a4849957ef972c0ce96eedce125945146a602a695e8aade761466a0dbf2257a3a69a41d85e600f659ab738293cf75bd8a345e7b92bbffb19ae3d6387755bb0");
    hex_append(pkt, "e09324a6afd177ac0ebee4df2bdc3826db8e0ce65e7aa63221e02a77cdaa348bcce6d83540767be97d01f0238213ebe0b839c0668f057ebd0d1d6d7988daffabac9a6f4019a4fc031b4687015043e290f4734db5f799cbe451e7");
    hex_append(pkt, "edd818d2aac17599395df449b3e0614672bf1365c1c3eb8712200e0ae3c412a10d3ad719b9a3c4501ebc063d5d59402faadf104b1d5af6b915dc76f202fed67aba7ab617d766de13c40c45a0722555e832c5013003000001242b");
    hex_append(pkt, "000000047c030000c4e1c700b0332c714c8d248506293ac8d82e427c9fd4bb5a1e3328e26b3e0b86e100771324153a7c6d1015ba95045c4a63769147e58c38695bd180a3cd229f8160969a6482f34571590c944825265720f097");
    hex_append(pkt, "fdb99d9619330cc3eba082d6d2d89cdb5332fefd3973ac34cea65211b980fd9c4a297d61d10e67acee96645623df04cc8f7634fa99ec871cfef17d074191c87b2d71ebee9444d04d46cc80eec90aa3f74062874e77e2db90a646");
    hex_append(pkt, "62831bc9ef9cc1176064");
}

fn load_gop_2(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12001a01c8");
}

fn load_gop_3(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032ea013006001248492b000000047c030000bfb7ad938bd0438d947b41e238808c008eb8886dc956cb72a4a94b41234e269a06c8a1dc75cc05137f2460fe35feb4199b637ce22b66cdfd921b3c8ed5b23ef2b139ed3992b3");
    hex_append(pkt, "5947d5572bb26568e91aadbbdf57557ea3d2d6f7575905c3156c1e602255a957e1f9f89b357bdd5d176c69431ac2a34e107b050ea01e82ab1697fa22b5d9515dd4af12bf56b0df350e5e2626b60508f0a46d93c3c7bb2c6344f7");
    hex_append(pkt, "af356e469c0b0140e619e5d7f562d683667890476e65ccb86ea6b48441eed76961b29ac2e7c8d4ccd55375d90231f10101a5ae4523020206a4d0c0");
}

fn load_gop_4(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12001a0198");
}

fn load_gop_5(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032bc02280600824924b56f0061830c102f1000b06fa99bfa402f893a41f84a284e78e0c7ba7578f3f69862575898873fa4ef160befb2cfe71a7749c02957b45605fba8c82f653a573f80be7e9d31c1bcb4549c9bbe4b12c1");
    hex_append(pkt, "ad323319df71917e0a0222dc007a17e63818980f67121cee9ee02cc9ecc9cbb4654bd09d01598a02294fd5b81ae99d7ef2c8513f77e3b1430709556c7d4404506b3b183fbef5f1ee1d3295651c3991b57dc4e207e6918daeb785");
    hex_append(pkt, "bc4ea9597c56f43c641bc110b4e8ac25c8010dff3a71b5a7f9679b0ce59407bff95a2cc5bfca0d63ad1644bd0a2742cd92ef99b6cd42699e21159907e1d938bce20080283e1ecc02d2038bf2d63082bb7caed72521a3fab2dd88");
    hex_append(pkt, "a821503b8804535cbe1a68b7d1af9dba51ce95dccc97764ea788a04a5afeaa401536ecf8291ea11602abb8062fc8f4c069731832f901300a000492922b0000000440030000cace1e08be0432203a33d582174d534d36dc71eb72");
    hex_append(pkt, "7c44d3ab0a35b7d3e9abaa588dc8d75b3e2db3c5d346092797dfb40dfab382245ca788cb595bc5917fa8930fe37c273a4a186f933173b7442057726129113a0a750f176cc168bd51a96f2ad3b695f30c9f3caa0f8f5adc268a63");
    hex_append(pkt, "a8446f6186065605e760dec44025f48671b715fef1397f7946e4b40efb8b06cf1610be6bf10a5348b5dc6f5b4ee6b495861a8116daf2705193f1267d836a6c15e7df6bb9a455179eaa5bf9273119eb915a2ed0a2abea957b7f5c");
    hex_append(pkt, "301b459d638d2d9ac7d33736b67e38bd17cfb292b038af0666677b71309aeef990");
}

fn load_gop_6(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12001a01a8");
}

fn load_gop_7(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032bd02300e000924922b00000004040000d1af8297d8e910177ce300b54806886082b845465ca2fcfed4ccf64b1b3dc7f5d0750d5d78231af54e92c5747b4ba3cf12509d320743fc54908a0dd69dc65350f3fd4c9c9755a9");
    hex_append(pkt, "e892b4e2be72cd7d94a72d406147c0ce396d6f181a6bbaa350c038c5ab7716761d18d1b272d7f6a979783aaefa280dc105f2900ca6e81629adabc852fadcc402abdbd7d31b2e38b200d9ed497f95e2920f543de002b687c9bfa5");
    hex_append(pkt, "3a709dababcfded670c474f16d4bd6b1fb48ce051ff7f20f1f0fe672ae3f54b52dc54b4c6f914dc1f1857ceaea48247b4ec70bae93b483142c33d20cf85ab157f42f036839e12af301118888185cf9d37c232a8c1bc163527502");
    hex_append(pkt, "07b1aa643def762ed7d46759d2e1436f4755e678df2c5c9f63ac53fd4ba4bf048bd59efb6e353c6aee173092e2250e8ee0bdaae0");
}

fn load_tile_0(pkt: u8[>..]&) {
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

fn load_tile_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032c7033201e0400000036826002084521405650000dfdd3aed39a183e138fa53e746e2334b8a7d2d4275e0f509e787dfb17025c5a579e6eb3bdfee0381651a4820dca8193e34c31ea3c6fb61343f589fd5c7ab2176a048f8");
    hex_append(pkt, "add02155f84c427b017e361cbbfd9fd982a77739ef930a8f9e7abc5a9aede7c5658eb571ee6d2e223ffe9a54535d14272be2cf8817b4b5693265ca7688739b3331045a187081f0714f002dcdc3eebf660e87e9e6853e03a4ce13");
    hex_append(pkt, "13086e2859d43f327b757da13341747f00b852052c7baaf34b7113bfc18e24d59cbed7836ff946d6c994a0b2e02710799b8647250d9d30aff4651c39b90f15ca46f31e8e9cdb317e8c3e9a328aebb0f92e7f38ae52f5b97c1b19");
    hex_append(pkt, "3ff0e3e1d09a7ccf2c3277eafcbad8320150e96eb6248838e1184bcc40305c34a7a877befd98280651ee6e98f94353a93f2590b4b4ec7835f22b34efc2f00b6206a9ac194513b8d5f893b9a62f86165fa705bcb4661e55a005f8");
    hex_append(pkt, "11dabf213bf0e2880991d98fd17783b2700efb9e04137c36c93c7fa5f320b591939ef5eb9d1c9f7b6b1bf8051fae18ade2d8c995442be888ac4aae8777bc4f6d5e434cda98a6ff92ea39cb24883e3fe12218a7d17a61f8e8758f");
    hex_append(pkt, "e91b883a50a4b096c454");
}

fn load_lr_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0d000000f957ffc421590202021432960810030321fef0e6da7f201fd00818041400000000008aa81210290aa8e22e7d67d77c79f451fff8c95ae7165e366bbeb3481626ef379a6f506e7ac70aabdb6c666bbb108ed55a");
    hex_append(pkt, "450e14d949b7f0e2fbf79a2f44f81c138ebaa44d494a760dd78a96a812e89390dcfe8fb7e9b4f70617e0f7e8fe824b7a350237153f7f6bbb151406ea2972586faeaa377d839a6441614a27a792958b580920d62bece6e812dda3");
    hex_append(pkt, "0e3a1801d2b5d61a5cf2a20d1c01c7dfbfbdd148f44aa5f2ca36d7fdceb9b900df336771808bacfc9609fa4e5a43466394e626431352c7779eda14f9d7b27e44fa19298b089e2fedf4fd69df42b91bcade03be5972e729457858");
    hex_append(pkt, "4b102faa7236e661303a54957a9cd5f8a5c6f4237c09446be37d51ce318755dd6f34541a0293cf7c6764e36ae8c72f1e1e3cfe0e03d8d8bb3b65ad0e111b7d860ed37e1a28ac6000e70f9cd8b0cfb3767d47c598f7bbb9e1e0f2");
    hex_append(pkt, "1ee65009b613cda0c60574eaa2c6c216df0c52fd3aa97ebe6ba854312ead8af27b920065e1e19aa36e8c850f83e1dffd2f225060dce7a1d75be1f934b031ed0d718dae24458f17e03ea05ecd92917098628830eaee75fddd41bd");
    hex_append(pkt, "3fd83222343509debd8c2b8c87ed68b379a4e9c7830d1542d1864f24605af594ae9cfad0c8f471469231f9ab9c7ddc8555b6131c5fc5fdd061b0851a04db5c40bff12f46fc805c1b84fc7aa4e04375946ecb7c568a6992565b33");
    hex_append(pkt, "0c9a80f4e15cc1983874f881baa24df12845aa4ab0e910e7f23410f0618901726c699e83651ca7ddb125d46fbfd184bbb6fd97ee4d4a06e71cc9c4afba91178a31730b8f8249249635872148c1c950032218863ed6cca0e4e9a2");
    hex_append(pkt, "decf3aed512eff82936fa2fb19072e325e29034d67b0d09d01c82dc7c4e7e86667faa43e49bef4c30c020c109d20d8f42d873ef7b1b53b5963add94c9093b985ce1f3d4049e1762baa3c19b3d12abb9645bf7452c1bcce6ffa0f");
    hex_append(pkt, "e9b180681cca9bb41829b20b4c13489e00105bc537cf9c2f6d5a6de5ff0bb3da5d0dca1d5676542164937fdb753c833129ecd7f68aa6d6a17ebb836bdc639d144c224a7ba509997284a8aa226c23ee066d436ccb42bc0390e19d");
    hex_append(pkt, "cf5ffe1b1a93055cb8e0bc2185a148f8631eaa6a1797ea2e9b62f9cd005d17ea27b78f4b03f0fc31b4d960a61f52f128f0c1f8ec456f79014c0b8c58606ccb67d919bb052e1012ab3b63f7304ca29eaa4f17639d1e8c0cc0cb16");
    hex_append(pkt, "72e6a3504284ecf48efeed9ed81dbcb02da80a2d2dc73e672c03e857f6e1c46d3f811a4316bc339a87bd889d21d747db520b8f0d5bd7bf5fffb566716059234d520f0fa6f7bce733b510e8b92f3679321723524d2d1cf70f2f9e");
    hex_append(pkt, "e47abe46876530b3c982c22084bdab23c7438c8524dfcb349d916ace1d9b1155d2301d11bf20befd4ee0884c3bb3a7c5b59b483c96b78556bbf95efa6d4e4b0cb6a39cf744c88d05c16dee48");
}

fn load_lr_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "1200329d01300a2001401006d277f1c9c3a2c3619e5841022ab000f22864237086e90fb7b09b562a5214a7c1a1238133078cc0d2ef4b9ab8b51438f376e751f1f57020cb3a9200895afe9f99ec5e123c6cdb608cd0a9d1611af4");
    hex_append(pkt, "bbe07c5b9eb5aca3a7042d855d183209bde8c39d881085ac1d926e889219998ea074b8602a8f9a15d4be42dd56724fb13a6b9d022cd4b30fb4aaead6df72ddf029cb2eb07c171f10");
}

fn load_sr_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0b0200000519bfdf12bec010329e121002c84800208000084001e0d8fd0a1075b7af1f0c5f32a88f59bfb3d6006f0848d9bfcb1565f7643a459ed7bdb15119d921857acc3f1ee28a2e47cfc9cddfc65bd79f58fef806b9");
    hex_append(pkt, "8d28fb7c1d4d9635fa2916159ae6c98bc13678f8e601e9f4fefee35bacb8220147a507a2ed4a8d32a3c0813e8bcaaab5f3928317f02b335e26bcb1b3cd6cd5f54d11c359f783b962416ee2030d989b572d66f005a7c6decdadee");
    hex_append(pkt, "e958f47ca700ef0eba104453140a85a2542f718eafc9fe21faa086dbe16d13df84b3e985504b33b371e3eb314c5b0f9bd37022c9d2e4f06c1e3265ce0f3405a0c782f19995acbb9094b2727972a95c408969e73a5964e39f2fc7");
    hex_append(pkt, "3c8c1eaf50c01578158364c69d2721be7aa511c1a9ca7f50cf11dd768c5a79f120b2e2fd7d44a66263b1396b32a0e703cd5e0dc6bd4c2623661f00ddad748a89fd2a796be236b0090cfb0474f0c05be9129c10144d188b802528");
    hex_append(pkt, "1c646d0a50edbd9bde748918e06f0d896ae71e27d1f3e399b5d3c9518059297d7200792b6123a74a5f2ee13ce0ecee097032ec1a53100fb3b3f7ebc3eaca0fa1ef01ccedf27ed2aca96f809410a4326a438dca214a88a63ba06c");
    hex_append(pkt, "09eab66c23fb1feb5c19955883cba94355d97548763c4750e6d40bfc335851bf654688a9c236a45444349ceccc7e1eb8bd4981d1b0808c35356099fba8110de8aa4aa4fb541a1c1d201905be0b9a9c4dc4d88d9e630dfa57a6fe");
    hex_append(pkt, "24c2864df1acd0b38495e4a5da366a29a0dd8819ba7ec0300b68c4b040061c6a478c3c4a716aafd8b23d8a745daa425320dde6991ff68cc30448276841d3c44a5132df1023f42776746c07211a2d7ab2a9342e899d8a5553052a");
    hex_append(pkt, "3a10524ed118bde089cd23a873eb0843f21378f099af539008f7e4feb2f7b5eb500d5b5434372768290482cc7013aa77f06064e8b9a2e74379f063032a7251abca76c8005e9812ef1db876c130c357408000248e6bcb99563468");
    hex_append(pkt, "27e00e33290a858f56fd74438b8de9b7073aa5bb1274d49c9ab9aeadfb8ef8503beaf49dd29fc29880111d7c4cf734d874b685018c82705e05310c9f160799d1f10a878b8649f97026b0578dd70f6083a0f808d804080f90b2d7");
    hex_append(pkt, "6e920a5c12b1aecfa021528bda1caaba70a593b9ee343fd98dcf058cb617d09dfbcd100ee194e3264ec4c4f66878d18bc14123dac7e63e6c682b13592ab344e444d4774185ebb64e5095e8bd0c3087d3d9b35cb9fd38d98499db");
    hex_append(pkt, "e596f067618246d9b3b8203b5560a802997a4762d9ceb1a1edf58cbe2284c892e8e85e6b202426ea915ae718d751f91be5582f8108fde1cd6945d02110abc765c7b20f7e0c439e8b6cb6f9fda7774f8c59aede79fe355d8298ab");
    hex_append(pkt, "4b1c1ef17ece1fe751ce781dd68651ca90589844c8157986f320757cca41413a3c42f8e636dd9c00da14a0fa2fc245fc6de4c0ff82b00cb76e8ec6203d8a9d483f3a5c32875673ba61cd0052b3695608e973c57a9776f38a5dd5");
    hex_append(pkt, "0601dab29bf44ed98b939f83edb365b7a0b452b4debb7586b9a9a9aec5bbb0c9c74defa0cf58ed57620d8b48ee71ab81f1c811866e4b06d615f64a89d31eccbb8d72a6dfa2ac5c69cd1db54b6830087805634a4051ac1a12989c");
    hex_append(pkt, "5f53ea1b88fb29aa60bd736801ce1bd59d26efd201e8ff3161c5d7ccc4b0ecdd7aa75c33d84f40a855ede6ea8ff867c05d59df56dfc9c3c651b96c2b14b30c56c60a74e1a6ee8d36089ef5cb0e4812d150f4fe628971f648bf0c");
    hex_append(pkt, "246eda7becbf4ae1e4961a928e7361faf5796acc01e20a519beda01800abbea90a14c0d9efa1bd38bf3392afbebc063821c356c0889472620ca6eb92c6d267a8800fb4b7a4b6583967ca3b46fabe5db788f9402fa315598185ad");
    hex_append(pkt, "165ee426de8e94bd827a63cdd03cbf60c73fc162ed552d7c199b5c8d1259ce100de93e7801b2228ca5c84fae94d1ec53448590c9fa3a96f9f1638888e9bab7f6fb6dfff9239a6d365bb9517bb32fa94a618270ef0918cd04336b");
    hex_append(pkt, "2be094b9ed1637c2613917e93237076bb116bf8c32d825a2412ce97e8009a4c6d7c566aaba3406b1395931903cf3f1286c12c0ca353207edabfe4224da38e07095a638d56e991be219bbaa43ebcffbe8982054cc5f1ff7d37881");
    hex_append(pkt, "b8c0c7f26f6ebe4fe21fa2df149115099b862716c8687dcb9fd11c0f87c707ffb9b289566868c29d694fd7964eaa63d360c4cd12fd5630c048e73467af3023523d5d2cf0fd64c7ffcb7db4ccc5febf666fbb2e469b83d37289ac");
    hex_append(pkt, "525e108a87c255aa790c3b19d6e5b0bb10bb0faf05badd3346d44b76a92ededbf085e92d37c593580972485981823178fe3f99cd88a534d8936453ac2a325cd1dc657cb3957454618870581ad1f701edfeebccbd984f1b3424cd");
    hex_append(pkt, "c719865684ca606125c04566e3a58761959edc59056a423721843cb654e99cd762ee77f265dd14d2c7b2c4a063180950b5117fbeb2b8790c3b7be1ac78864bd025400bd568b5cee7cb05eaa9d6c2de6b5a775d69d46d04f1bffc");
    hex_append(pkt, "56233f316254d8571a13985ba21a626a756389175286b4af5c55f77bffdf7ea56e3c864d4014a6ea15a799fec9bc27893e639f3350157d53d95b37e8993f1e9316796f4ca633ba3a2a05d101bc3f1f45f4e38052d75d8b4b1c5b");
    hex_append(pkt, "a31e0f61972d1ab2f97d2c064c9041d4dc06deb7c10a0634909c44358ee0f6bc457b1f52bf595eb67aaf9ceb6af35dbe48d96840a42e4e061a75aa3aaf902ee4cd54e5bb5cb76f7ba0b26d2f705bf9c16807d4423308a29186fc");
    hex_append(pkt, "8eb1f425f5ca16320179bfdaac9ae597c929e4ae88c37476280e120241586cba0fc020c4fdfb7f06c9b4f7cc76a06f30464580aec5d77da4554b026d1b1d8dc86bac540a8b55fe444253da6888fae3ccdcdc31965d3b679bdfda");
    hex_append(pkt, "19ac1a3b438d5e430ec9655ddd8cf577ebeaa16ac4375dfed0e74cfd04f56fadad964f1985aaf89d8809599ab08746e71a152b554d622836dfbca78e1fa419cd5ddf8846c3e95af4339b037c7c992498a5cb34620d7801f13d29");
    hex_append(pkt, "c00487a06d3fd3c1d10b968d8c7ad73dd3b8f1045f5fe27dbc6d426b5bc3920b503b91a7847cbfabb259c4aa258d850007f90810a52ec1b6dd32c996b33a6689ead1fe8fd2400c3fde0eb6bc4b6f456e90c3e718d619c2fda5fc");
    hex_append(pkt, "39df47f55d4108b2d0706be087c8aae1a8aa3b170fd0880620e51e72faaf129ec731fca082aff0d394425b0fa2c2eb5779ba3598a2fa24ea4ab97855f7b756209ae8482e14fffddeb03b4b224394fde9db3e36c4bd41fef708a1");
    hex_append(pkt, "97b60d8a74d90f23d213efe0");
}

fn load_sr_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032e704300200000000b2a400000010080000b50bb97a44cd42e0b74325e9442e254a367258cdf1952ece977bd867baec10bfe2e11fcb828fbaeb0943b9ad94ce16538dba1ea35f51a3781268f18f4d994de44cbae58f3d36");
    hex_append(pkt, "060b9aa050dd5e8b49b7107074b5d60b7aec5e760c831bbeb979bd039fefbe1e26b5c1d95d06a8d427b1f4088c91ac03ea35246d350959a12a351b28ce4b9ebcdbf6994c9fd8ef1b3c8a5a56f376f5ef5054f0bbee5ef898567e");
    hex_append(pkt, "1e37f1e009f8126f7c8dc32622d0584949f6782b33e9cd0536e9c033ed2925070cd9b35b7d62a8c4d81d8f68bacd5d521044fb8bfc9f17bc1c020edfa1f252d0943934ce8c1abe5e17646d243242234b7d4dbed5633e5b912e24");
    hex_append(pkt, "e0fa077de0ea0fdf788f651c752639279d5c8f0cc4a964b25de765f32b4d57b26d1bc9a751a583aa8af9de45aaffa0a3c7aab70113183a236f363011e82b5d81bf663dc8a4c7e0ed2b21143e20e91c853b2837b62becc1f4a813");
    hex_append(pkt, "e7dd27d3f34443bb9c9d4a6c9dc70379555242798c88c8954eab5a9d500be6aa04cc43e72209a01cce04780f6fe668d7b74485ee8f5dfae25773694e78334f17e56842ce33afaab16e7b3938df977774f5dd1774d16d6c91bb81");
    hex_append(pkt, "65c73b4c2e624d42c8d6752a695ea587308e8060829fcb3a56198d7114ae3f9e53c746d2794e8d6c643335b2afa7f2644565d2f59ca6d328e56ac7860f8385a607aeb7bc435b3e8492798da3d545a4287e76d0d2b46fed001423");
    hex_append(pkt, "832727438f6a5928c7d2b1c067453049ad9142df7c3ba81ce7c827bb7508d24d6050ef4f99193ea2f3fe88796050796cc0bd1ee24456deb894d94d4ee5c5c02956226558eadec5a85d94dedb17510c80");
}

fn load_mono_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a090000000227fe6d7c953280021000890104082c80cf0b34ffc7c93f96967910a5c71dd4d4856ecbebeb78061dd448e147423184463533653ef06c1221f1b63a086a2282ad990e0b4b29ef8bedfce0da3ec0ffe9306d5e");
    hex_append(pkt, "4c53801a99b8c9ede4037b34f187cc1b8a2dae14246bdc3c68bf2876fe37efe403c7b98222cd9924ab32a84a876f572611f87e1a6933bb7503fd22cb0531c04ba13337dd26f71625cc47283d54c432a4b6f6e74cdb6ee7635b1d");
    hex_append(pkt, "da0dceed2de819407275be984eaa116f65dfc3a64929c30bb99d9e249a800185cece13e539a95566a3feece9c31f40925fa0779dd17dad18440fa55ea9e36d7c0f1e44ebefbee9e07bbe6a64d5c325b1d9b5c6d6bb56feff2260");
    hex_append(pkt, "e8f8");
}

fn load_mono_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "120032643003c080000046b00208092ea000d05bd56acb63771379bbbb226d0f4253348feab7228402cc644910fabf7d06c74f5a7df06a06e18ee55e63e5c30c30f6cff41432e4fe716eba610ac3cd437a652b2417d70f98c1a2");
    hex_append(pkt, "851884fdb7f052d2ce41342fe364");
}

fn load_mono_2(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "1200327c30040104000046b00208092ea000d08490ad04e72e15146b830c62ddb76760713b328be490241ef3ea8d24c042d004d8023cadc71b8ca9be33d69b50c32e73856b8111b02f1f1835007abfb89f1de7cbe906607c36a8");
    hex_append(pkt, "927e449468807654e5a88d053f159b29913f72be20e389b253cdc4f6d53c75dd27cc0d77c840");
}

fn load_scc_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0a00000003b7fff36be00132d50c1400a030102ef86dd650fba5488e3e639de1f85f072c9a1b3f7a3174dbfc93388cdbf770ff6a14d828ac700bca53bfe8faaa83c99426ed32292612249e056c8a698f5d584750cd149a");
    hex_append(pkt, "04dfdc8cb27f85ecfae05be5b48694fb668cc1c97ed10d5ee76e72002131dafa127c080ca7df268d28b8bb7ccfa2a43a98c85a76817d87cb05da9a7cb2fe34e8ec917b1c29cd2bbba9ae84a16237a7df6bbe14c16324932ff789");
    hex_append(pkt, "3c7c3df97984e944b773f55c370ccc5ef3d088ff3a3864cad3e09bdf2398152470b585d4a9e525371be936e2784eb35bc344609602a4f3262822a6f1e69ba0b5661974dff4e6bf8c851075f53911d4cf7ddc4f140018f3e9885c");
    hex_append(pkt, "1ce82d50004d043b6d582bf1cc3c6b3fd614658cd4e252fa08512805b207699e9cd7c6b40c143f919dc8c200650e8314c32e6ac8299e4d386ebb4449814b3f76bdfc4614c32eb505e20e530da6ad64c4346d98141dd0a21a2515");
    hex_append(pkt, "f19f6c62b01448fd9451414d4022bc47757cc840d7d719d8a7717225ad5d3c6637818ddd9096d8c37b20bad5bae98d62c7d77bbb3332af385caab350fb0d61bb55e2a7128ad6eabf8d2c522667e4f6052473f8900e708dd1447a");
    hex_append(pkt, "32c55127403c55e39bc35e7b7cbc2af096bbd24dde9d07f7e2ebcb8f582cd79ee7ebe7c63adee3db0ec9c46cd880bf02bb8cb4da69ef41cbe9e3ce05e7555ec4213277ad0a145b4f6d83addca5cf1a0fe3ba2bf12e5120d63bdb");
    hex_append(pkt, "50f81cc41023758d6f2d6ac57c8269fa0baf1db3d54d2e9221fb656adac5990c4f1cd69399cd6c7ca1dcc56f48795500b65aa466deabbcca48c76de3b4ccea9a3d54fe8fb78a8190617245260dcc497b614f184744d15097d358");
    hex_append(pkt, "2fa19c4ca4958b1b2f9f0820405714eaf5afd2a7236474e8ddd86a3de09c73e3d9b591a21247e96c3c0dafe19113e7f7bcd72d1b36ffa19cbb539f281e0627db91d934ca48d8114d0e1c68f4eb933e38da5e4e84db5d9a70607b");
    hex_append(pkt, "91584abce1312439a6916e352ae173e22a8cbb14d7e24a86f715f25dba922e897ab76aaecab3f9b60ac13e89af4bde7452d507a2556c0cd361df77190f2db58694c63922c439678361cd53fd6bc19dc6a39a3765e8bd5787bceb");
    hex_append(pkt, "8e6e6de3264a28fe120af543c25823ffb4c18a4b7b2c31a45e5bc930af5d9c852add06acc181a13c1478d8d778dca06446176ef79b7a23cd6a253044d7d8994bc757c941a91f14fdb09e9d2fd9df46bfb1787fe287e7463538f6");
    hex_append(pkt, "790082024b14c302f1deebbccc35a5fd25e05314598c7581c042f8abdea2d9da02a69937185a8f4df0a739cfd9ce3a0150487d8e26d89ea629706ea925f8b468155fe4552f014a8e6e6fdc621db9bfb0e6f2396872e1c2fa5a34");
    hex_append(pkt, "9485b1d92b22a3785d8890bbd491587b076f7151c6bec021f0676390bea81c331e7ab8b2a7831249ae8e809134ed9c0be5a6aa6458b6fdd1ef4550cbd19f1df9f2336141f42e92dab6dace41263d2547151955a96e6f281b0f38");
    hex_append(pkt, "a9c6958d60d23a191542a320036e7e8c63937e45771413f3db92b3eec873d2c3826badbbd08a7cfa0a1d9fcff5bedfbbbccfa27fd8ce9385bd68f4f119d51e9e363a696eb4743032420343ee4efa0dd045269195039f93a72625");
    hex_append(pkt, "7886c069ad8e6906d728d9bcf5ad2a7d1fcfe75a4cca9fe0558b05f6d346f8a4fc270b1775d510f7c5d6afdf6f8e4c5e2e03db5a48051de6f34a5d0f3672d9c452040310d978fddd1afee2f218ecfc38734429df71ee81c0d8bd");
    hex_append(pkt, "21648a5b6da601b5084ec512c3f1625d2d52d0192181a89a34ba22135eabeeafd668046fe6e176153f3c04e2a08f141a6f853cc1a7dd93ad2ef1d8065c1a271165b8c96875718223417cf3c93b9372a123510857a28b73da8166");
    hex_append(pkt, "f97a4c75bc212e0ed7d5b0fba125e1a96b03de82a5b124e7b6a391857f1546c9e7c529c3ba063128e423cdf08b29294427992784d1edc0874ee9b201b427746f83147f625aa671e82017f93821b9f90c415f01d5fbf707f0b88c");
    hex_append(pkt, "7dd48881551267fabb05ca6030f704784dcf6016a355a9295fc6e5b54183515b8b18e1aa716169c67913456717e739c72298ad7ec883ab915d5304d41fb685ec0b1df1df8b817a72be053e3cf6e36bece7ea8a6683822cc1546d");
    hex_append(pkt, "79421f909600b333a7b72c0ca55a72109d87d16532007dd5ba95e5463ed3194e5ac0903f04f6394da4153cac212dc099f6ac245a9a466aa826105de781fb3a0d0303381fb3d92e5259a2868e610c664b8b5d657abc7fc59c5a97");
    hex_append(pkt, "2fd8577d2bff73fc1b90ceb8416e72acfd1c");
}

fn load_scc_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "1200323d3201e040000023450000004400dd6db5ad8fb53db68896297f06992a4105fa41a3ccea83728fd39f14cee980065d06719e279489ee9d932a855108e7bb");
}

fn load_tenbit_pkt(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0a000000019ff9b5f28080320e10009d8000020000000057b6ce2b");
}

var g_dec:   kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_work:  kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_rf:    kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_wm:    kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_lr:    kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_frm:   kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };
var g_fails: i64                          = 0;

fn av1_check_frame(
    pkt: const u8[:],
    w:   i64,
    h:   i64,
    fmt: kometa_video::PixelFormat,
    key: bool,
    crc: u32,
) {
    let err = kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt, g_frm);
    if !kometa_video::ok(err) || !g_dec.last_shown || g_frm.keyframe != key || g_frm.width != w || g_frm.height != h || g_frm.format != fmt {
        let is_ih = err == kometa_video::VideoError.InvalidHeader;
        let is_cb = err == kometa_video::VideoError.CorruptedBitstream;
        print("FAIL meta ok=", kometa_video::ok(err), " ih=", is_ih, " cb=", is_cb, " cnt=", g_dec.frame_cnt, " have_hdr=", g_dec.have_hdr, " tgot=", g_dec.tiles_got, " texp=", g_dec.n_tiles_exp, " shown=", g_dec.last_shown, " gw=", g_frm.width, " gh=", g_frm.height, " gk=", g_frm.keyframe, "\n");
        g_fails += 1;
        return;
    }
    let got = frame_yuv_crc32(g_frm);
    if got != crc {
        let cy = ~crc32_update(0xFFFFFFFF, g_frm.y_data[..], g_frm.y_stride, w, h);
        let cw = g_frm.chroma_width;
        let ch = g_frm.chroma_height;
        let has_uv = g_frm.format != kometa_video::PixelFormat.Gray8;
        let cu = if has_uv { ~crc32_update(0xFFFFFFFF, g_frm.u_data[..], g_frm.uv_stride, cw, ch) } else { 0 };
        let cv = if has_uv { ~crc32_update(0xFFFFFFFF, g_frm.v_data[..], g_frm.uv_stride, cw, ch) } else { 0 };
        print("FAIL crc cnt=", g_dec.frame_cnt, " w=", w, " h=", h, " got=", got, " exp=", crc, " Y=", cy, " U=", cu, " V=", cv, "\n");
        g_fails += 1;
    }
}

fn av1_check_hidden(pkt: const u8[:], exp_cnt: i64) {
    let err = kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt, g_frm);
    if !kometa_video::ok(err) || g_dec.last_shown || g_dec.frame_cnt != exp_cnt {
        print("FAIL hidden ok=", kometa_video::ok(err), " shown=", g_dec.last_shown, " cnt=", g_dec.frame_cnt, "\n");
        g_fails += 1;
    }
}

fn test_gop_and_altref() {
    kometa_video::av1_init(g_dec, g_work, g_rf, g_wm, g_lr);
    let y420 = kometa_video::PixelFormat.Yuv420p;
    var pkt: u8[>..] = [];

    load_gop_0(pkt); av1_check_frame(pkt[..], 64, 64, y420, true, 0xea0d5692);
    load_gop_1(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0x314cdfae);
    load_gop_2(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0xcd15205c);
    load_gop_3(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0x65347fc6);
    load_gop_4(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0x515ef02c);
    load_gop_5(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0x88061b32);
    load_gop_6(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0xc64ca18a);
    load_gop_7(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0x5027b981);
    print("--- gop cnt=", g_dec.frame_cnt, "\n");

    // Separate hidden AltRef TU (last_shown == false) followed by visible + show_existing_frame
    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_gop_0(pkt); av1_check_frame(pkt[..], 64, 64, y420, true, 0xea0d5692);
    load_gop_1(pkt);
    av1_check_hidden(pkt[0..448], 1);
    var p4: u8[>..] = [];
    load_gop_4(p4);
    av1_check_frame(p4[..], 64, 64, y420, false, 0x515ef02c);
    av1_check_hidden(pkt[448..710], 2);
    av1_check_frame(pkt[710..910], 64, 64, y420, false, 0x314cdfae);
    load_gop_2(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0xcd15205c);
    print("--- gop_split cnt=", g_dec.frame_cnt, "\n");
}

fn test_multitile_lr_sr() {
    let y420 = kometa_video::PixelFormat.Yuv420p;
    var pkt: u8[>..] = [];

    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_tile_0(pkt); av1_check_frame(pkt[..], 192, 160, y420, true, 0x6cec32a0);
    load_tile_1(pkt); av1_check_frame(pkt[..], 192, 160, y420, false, 0xe8892b0a);
    print("--- tile cnt=", g_dec.frame_cnt, "\n");

    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_lr_0(pkt); av1_check_frame(pkt[..], 64, 64, y420, true, 0x9841d6fb);
    load_lr_1(pkt); av1_check_frame(pkt[..], 64, 64, y420, false, 0xd51148a1);
    print("--- lr cnt=", g_dec.frame_cnt, "\n");

    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_sr_0(pkt); av1_check_frame(pkt[..], 128, 96, y420, true, 0x3030c103);
    load_sr_1(pkt); av1_check_frame(pkt[..], 128, 96, y420, false, 0xb13a6ca2);
    print("--- sr cnt=", g_dec.frame_cnt, "\n");
}

fn test_scc_and_monochrome() {
    var pkt: u8[>..] = [];

    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_scc_0(pkt); av1_check_frame(pkt[..], 256, 128, kometa_video::PixelFormat.Yuv420p, true, 0x10ac1acf);
    load_scc_1(pkt); av1_check_frame(pkt[..], 256, 128, kometa_video::PixelFormat.Yuv420p, false, 0x3bceb748);
    print("--- scc cnt=", g_dec.frame_cnt, "\n");

    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_mono_0(pkt); av1_check_frame(pkt[..], 32, 32, kometa_video::PixelFormat.Gray8, true, 0xfbb4f60e);
    load_mono_1(pkt); av1_check_frame(pkt[..], 32, 32, kometa_video::PixelFormat.Gray8, false, 0xdc14ea92);
    load_mono_2(pkt); av1_check_frame(pkt[..], 32, 32, kometa_video::PixelFormat.Gray8, false, 0xf4fafeba);
    print("--- mono cnt=", g_dec.frame_cnt, "\n");
}

fn test_extradata_paths() {
    var pkt: u8[>..] = [];

    // Empty and 4-byte header-only av1C (fMP4 style) succeed without populating seq
    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    const EMPTY: u8[0] = [];
    assert(kometa_video::av1_set_extradata(g_dec, g_work, EMPTY[..]) == kometa_video::VideoError.Ok);
    assert(!g_dec.seq.valid);

    const HDR4: u8[4] = [0x81, 0x00, 0x0c, 0x00];
    assert(kometa_video::av1_set_extradata(g_dec, g_work, HDR4[..]) == kometa_video::VideoError.Ok);
    assert(!g_dec.seq.valid);
    load_mono_0(pkt);
    av1_check_frame(pkt[..], 32, 32, kometa_video::PixelFormat.Gray8, true, 0xfbb4f60e);

    // Full av1C supplies OBU_SEQ_HDR out-of-band so frames without SEQ_HDR decode cleanly
    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_mono_0(pkt);
    var av1c: u8[>..] = [0x81, 0x00, 0x0c, 0x00];
    for i in 2..13 { av1c.push(pkt[i]); }
    assert(kometa_video::av1_set_extradata(g_dec, g_work, av1c[..]) == kometa_video::VideoError.Ok);
    assert(g_dec.seq.valid);
    av1_check_frame(pkt[13..], 32, 32, kometa_video::PixelFormat.Gray8, true, 0xfbb4f60e);
    load_mono_1(pkt);
    av1_check_frame(pkt[..], 32, 32, kometa_video::PixelFormat.Gray8, false, 0xdc14ea92);

    // Extradata rejection cases
    const SHORT2:  u8[2] = [0x81, 0x00];
    const BAD_MK:  u8[4] = [0x01, 0x00, 0x00, 0x00];
    const BAD_OBU: u8[6] = [0x81, 0x00, 0x00, 0x00, 0x12, 0x00];
    assert(kometa_video::av1_set_extradata(g_dec, g_work, SHORT2[..]) == kometa_video::VideoError.InvalidHeader);
    assert(kometa_video::av1_set_extradata(g_dec, g_work, BAD_MK[..]) == kometa_video::VideoError.InvalidHeader);
    assert(kometa_video::av1_set_extradata(g_dec, g_work, BAD_OBU[..]) == kometa_video::VideoError.InvalidHeader);

    load_tenbit_pkt(pkt);
    var av1c10: u8[>..] = [0x81, 0x20, 0x0c, 0x00];
    for i in 2..14 { av1c10.push(pkt[i]); }
    assert(kometa_video::av1_set_extradata(g_dec, g_work, av1c10[..]) == kometa_video::VideoError.Ok);
    assert(g_dec.seq.valid && g_dec.seq.bit_depth == 10);

    // 12-bit sequence header rejected cleanly as UnsupportedFormat
    const AV1C_12BIT: u8[12] = [0x81, 0x40, 0x0c, 0x00, 0x0a, 0x06, 0x58, 0x0c, 0xff, 0xc0, 0xc6, 0x10];
    assert(kometa_video::av1_set_extradata(g_dec, g_work, AV1C_12BIT[..]) == kometa_video::VideoError.UnsupportedFormat);
}

fn test_error_paths() {
    var pkt: u8[>..] = [];
    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);

    const EMPTY: u8[0] = [];
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, EMPTY[..], g_frm) == kometa_video::VideoError.CorruptedBitstream);

    // Frame OBU before sequence header
    load_mono_0(pkt);
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt[13..], g_frm) == kometa_video::VideoError.InvalidHeader);

    // TD-only TU succeeds without emitting a frame
    const TD_ONLY: u8[2] = [0x12, 0x00];
    av1_check_hidden(TD_ONLY[..], 0);

    // 10-bit sequence header and keyframe decode cleanly to Yuv420p10le; 12-bit rejected
    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_tenbit_pkt(pkt);
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt[..], g_frm) == kometa_video::VideoError.Ok);
    assert(g_dec.last_shown && g_frm.is_valid());
    assert(g_frm.format == kometa_video::PixelFormat.Yuv420p10le && g_frm.bit_depth == 10);

    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    const TEN_OR_TWELVE_12BIT: u8[10] = [0x12, 0x00, 0x0a, 0x06, 0x58, 0x0c, 0xff, 0xc0, 0xc6, 0x10];
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, TEN_OR_TWELVE_12BIT[..], g_frm) == kometa_video::VideoError.UnsupportedFormat);

    // Populate sequence header only, then verify DPB/tile-group error rejections
    kometa_video::av1_reset(g_dec, g_work, g_rf, g_lr);
    load_gop_0(pkt);
    av1_check_hidden(pkt[0..15], 0);
    assert(g_dec.seq.valid);

    const TG_ONLY: u8[4] = [0x22, 0x02, 0x00, 0x00];
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, TG_ONLY[..], g_frm) == kometa_video::VideoError.InvalidHeader);

    load_gop_2(pkt);
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt[..], g_frm) == kometa_video::VideoError.CorruptedBitstream);

    load_gop_3(pkt);
    let e3 = kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt[..], g_frm);
    assert(e3 == kometa_video::VideoError.InvalidHeader || e3 == kometa_video::VideoError.CorruptedBitstream);

    load_gop_0(pkt);
    assert(!kometa_video::ok(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt[0..24], g_frm)));
}

fn main() {
    test_gop_and_altref();
    test_multitile_lr_sr();
    test_scc_and_monochrome();
    test_extradata_paths();
    test_error_paths();
    assert(g_fails == 0);
    print("codec av1 tests ok\n");
}
