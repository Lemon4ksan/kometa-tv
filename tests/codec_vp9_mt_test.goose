// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp9 mt tests ok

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

fn load_mt8_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "82498342001ff003f61038241c18a41002e87fd9f9bc7716fbd67e2eddfa340f69f53eb7a276bfd3f93b3fc6fcdb23f37e7f4f9a3b39129ed9ef7aedcb64bedf48adade3ec7abef4d2f651a534ba74f70bf5e635da993d975ced");
    hex_append(pkt, "fe33a87437a7f56370f44b9f8b757ab14279f00000000005bf7fbe5697fa92ba604a0e370d202779a8dff828ef0e397633be4c2e41f12c731490a660ae5fcf912787a80e9c37e062cf07f322684145888ce9425f45e19d9e6850");
    hex_append(pkt, "8f228e7537b9c661b8a270990d5af0508bcbf70c2a7ce1b67461ea55ba80e0ed2b934cfed4bd5509a6d94fb081fcadc6989f4b389bcc919f26d4314de3f3a84eee2ff7fa5718037baaff9671fdaa367f74a712eb87af5356100a");
    hex_append(pkt, "2b2cd5a3cf049a554418a37dc2c4b6fe8f125a34ec66be9c2e13fa8d31cfa750f256ba1cadef4197f2bd7a2fa06d5a7db5d6badaf395c338d41c97413b3f7c2137d14762ec8b37b4b5c0e1fc640d5a734412dea26d80421bd7b5");
    hex_append(pkt, "7c7fc22c66042718483e3fff6fe7b034dfa131e9578c42d598f4d4bf54ed4d2753a3bc6a06a494f7f064078ead35f0d349b822a800494bd7f5004a223e3e6bd381a33d8139ca3b8776eda31b56e46200e3f333941c22d86b8154");
    hex_append(pkt, "65b2dae73cb14b2ed706ea17820cf47ac4f96efdc1f20686865ebd4c7fc451d8f48c82e11a2698be8b8c5b7aac26654600deeab289f20845a17456826ec745ec5d73945de4efac366db3f984b768c908a40eab756565b4a4a871");
    hex_append(pkt, "7435733b95ccfb1261e821e32e389eefef2708005d00683b81fde5b471933c786139ad5b969937b56a6430ca5bc72cab7c8f70c5662260b89fd9732a1fe626672b16a54f6f4e734bfc3151a5389185e6754eef56cd05a8223692");
    hex_append(pkt, "70126b9879d2583b9e877728f31e0e2f42f238767fab5e791596bd37633af1f7dda82dfb48ebbb3d3e9fc7fd637c0e5304d2d09e930061cc5659cbf0b552ace80010f66771cb7faf11996bec4d4d8e00025ae62d95e9426107ec");
    hex_append(pkt, "5ca2e8e71c76f90fa21cb3d52f08c84f5265512e0881a65c32f8264953587fea20acfdcec62264df5986bba777e47db85a9d5d87e295edb0c12a5b8af0aeee7b95e99d442d737920fcb672979a32667a9b9be22aa908ce28a877");
    hex_append(pkt, "a22e971b547351d115b6adaf5110ba9d878467795880f05b19b2b7a874f342d750aee18fe50658898bec25013d69497e5e1f91615c45017db7b2b7d92a3cf6a19f5aeddc2c1f26914df51eddbf71819a0ff32428341395f0a4c8");
    hex_append(pkt, "7d4b7b81412ad0a7f5b9447225c8799aed56a2ae95922d480e760681d52ec2666bc5bf57b9d6faff9d7b359d2f16f567782c038f5e217ff5644ade87eca316ced63cf89f28c9287fc22326f909eb7d8f84a6c0affe33e323a578");
    hex_append(pkt, "1a34111cf857ec5f33de034ef91de6e938e342e248f8cf94d140158bf7253c937977c9694123131a92e2f33cb72054bae68d85ce1367d22c80e28aa19aa9279d8a9dd774f7314f489b91f0d4a76466c1fc90e2d972a8ce2c1678");
    hex_append(pkt, "e4204b74b512ed9eb33ca3413d9b321947ae1350441f4298e820b622d754ec431e4b551e0456689738c4d160bdeac6974de2b6b999fe9cad7a23a6be651474c8556f9b4b4a619ebed9e618e7df5fb17d832dfe05618b3b452cf3");
    hex_append(pkt, "c230d0465a267229198e1a87b60985cd253c2bef84703a3b1508a5e89e429bff2268dd5210c2e2c97ee18587a16b3ef4c35a035c1fef781282f8f670bd85f90f50eef306305bad2a5a3996bfae53b13a595e1befac3029277389");
    hex_append(pkt, "00b3606ea20decdc6032080c872f03767c57f8789eba9e1bf3c1e46c5462c228597ecfb0f88d3a6a8731401e928b848b7a003ef9f08544d5310be9ba3e20748e76167a16a32cd4ac1d8f2c88fffe767d2782c18cecc165ed0855");
    hex_append(pkt, "92c1124d5ef12b9c6a096b8308cf7b8abd878ee193c6c1128691b6fbc2992824c7245d89a4b2c04a95f3e84855c78502fb8a973879180009b088110e901230371c26e99ff6fd65658d49a9b625f11a8db855cff1350398758036");
    hex_append(pkt, "ac81d69e9d6d5b9a70844d6d2303bb71aa58238f538fd08b55166657f10eff31100fd7f0fe7ed11d18cffa6bdd12c0205bb4d646a41617b8f88d0caef373ac8272460f2291137fb7587a85ff1a221fa6ee3c6b993b8c4584070a");
    hex_append(pkt, "35d1d2602cdd730f6d8ab5fde1b3976fff399a92c6a7dcc4d33740e6f33cf6556b0e482024beda7f594c98b4cad99999b93c6b60b5cb55707959231fffffffd88d7ffb3710efffeee19a3c25fff971b103f5ffaeec4f63d85aa5");
    hex_append(pkt, "ea2fae2c791c003bc993f35d2017d6f88a393e77f7b37c26cc5a6ff579255996437ebfdb4f4fc335506ae744a57f296a53ee23fb396f9551731450b93b2f3325e03c9d004d3ed907502c5b87ffffbbfc7ff1ea2cb6d1c6ca3a6d");
    hex_append(pkt, "deb90d73a5efebee3b726732fbc62be9398dfc0173bc5414f1003c6258064145e5acc9f56736515bcc85522fdb6390735fb73e374176b53472d5ce4a005f6f57f551ec13c597b35abc16fea3746f0942c46dbd41cd205bcc2892");
    hex_append(pkt, "0b9de92515738ea759241de10807a8be02975ad97bba3a70f61ba8e0b84604fb5acc6bc8c91cb7fff6844f9c87ff0ec79bad60ff4789884a6d6f45c0130a48b87f5aa358c49437ee72689e4723d41d9d95b5b050b5c9e5797655");
    hex_append(pkt, "fd4ccfdafb50329098a201931be7af1b1bf700e0575e277fc3925bbaf403c7d441951b4557a3ce0cc7d0af5a40008ce0a1fe86517b1f28077adca1ef3c232a83076cb68ade1bd29d473a4559a4f9f69953e34f092292e61fd3e3");
    hex_append(pkt, "0134d27502da0fe3592e883e71f876e113d5aaa1650485067c24929855f83f765f5f46823a0c075034fa60e8617ca9aaf0630aabdcd5fb2a2955c375ce027cd5a76b2ea1fd6f9fd698a3b3aa319b675335cea805e86e1befe710");
    hex_append(pkt, "3e919a3df649ea1b059f02c60aefebce0d744bb4dc1da188a9746842aaaa71bfcfc24eac1d79fe03e820dde3e93049ceee370d20275ea7c7581c06cd4d066974314c6cca30b2d02fb1cb7ba596d00fa62d1c431832683d0dde3b");
    hex_append(pkt, "d2dfa50b3c04ffea44b8c0b4cd0b4dd6dcf874133fab4d616a346ff57ed5924829bdc88fbb42f9606b23d10ef0b55f403253006d6d07f2aeb079c3fffc7e4aa7ea307da88526e1833c71ac4488eb3e1c0e4f3a5977ede8c3636c");
    hex_append(pkt, "6e6c2ea592992e2ccf0b97842e62a96c7af2e6a610152175e937ceedbd097133fb396d02c26addfd5248204375584335a021905b14416a635e59e34b883d2809e28178509de6541d00fb3693cc7c8abb70e29cc0c753a9f73926");
    hex_append(pkt, "f8c91178e857f0e2f3f1ef3743f34969adce7ec29abe85ca8fde0214ef4a9701bd52facb48c608ef8552e7b018d2beb13316dfe5eabb97393956f342d10b3665e64a27a37bbdd25fdf9f8dc0aaf7b285b73de37878b762851485");
    hex_append(pkt, "733a894239e5f195ba44c9e17781c32b1932248bc2b5b4d8e1a39e97fb6e6d4928d3ed5fc4d38eaeaa5edf361b8fbe0f5a5396732be9e0db172c6abbc86a4b4c650dacccba41669156bff20c0f6f783f5bda996122573238d40c");
    hex_append(pkt, "3c597e4723e28bfb120fc651a87efb578911fffbedb0ce5573df75bdb91cf407355106d4e944844b00859213b58db13a06ddad7a2ce8fe31444a17ae5f6046cabf76eb05a6d64d97feec2c2f74a56d43d33466870f1555eec42c");
    hex_append(pkt, "198969c479bd1cd5d3598da8019fcb8d26c73553ea46a245bfd28a1324c0df03ffd1909296b2708c77fd314f66424c6974b888cadefb7080fd2ae7c446ac5e9f2380c80fbf7ae31bc7fd2e8ff9c18c6fb13a4c9804e10f74f6be");
    hex_append(pkt, "ec34d96dcf312403ed64e8100ee40febe99673fed89d46074c876635748ac246dd9e651a1681d782d189c3c139478cabc76076be9df7149008e6a962e027481729ef5413775b18c316ebb875459f953a7fe63a5fa22843009561");
    hex_append(pkt, "7dc324d5b36f52f3cf1fff955250e5dff4d71c2a349ce6ac547fe5d1a4eee04974cdfd50341d1fcf0fc9900b0b9a814fffd504e9cb22988ba38adfb5a05aebd4d08a08e1bed4f95d99281df9dcaa8d6b7927458df2067e0ba520");
}

fn load_mt8_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "86004092f0715404002276865aed60b337b4a1d34b8a043c1b60000000009e7f49943ff4645b47040d6fdf1debc4a7b4e053fc1b34eb0afe0bb42da43fc4ce448c353e678ad30e1ed84750a41c68f02242bb4a1116b264f750c7");
    hex_append(pkt, "8eb959ae8be0327350df3d814bbf6bb3b07882f7c8cb2cf62a92ca9763d5a204ccf508e84bcb0eef3435736fcd93da1e5ae5ff55d9a433edd1bc1354488314669da0d48dbd4d768956f5cf950622f7d4ea3fc2e4f4025b1ba0c1");
    hex_append(pkt, "fffc53808c233f2f007ee6a3b992a89caa09608d68a1d97fdebb5c420341b5c770d75fd378bf140d03e7a66c9e099e4c9e1c898292cd435aa9f87df369f47ca4d70b4e709944ab34104f557903703000832d21fbc6832eaf936e");
    hex_append(pkt, "65bd5cc17aaaae124e8ae376088b9780aa42a52c6acde1ff31911d6ae9e2b361c8447e5d49bff5f200ec30b48f36011fcda47167c4647876840380b4e9cde1725e1ddc0005a62c7473074a200067e8febc432df2f615d7271eef");
    hex_append(pkt, "73ab720d6d761abf28b45a29876af04bad29635f6191fd70026dac5d5368d1f1308a3b53bf9395386d4f0bb71620c6de51586b05c4904dae1f5a173e9b5303baab47bf6cb3f79c8fe94e0f38c1ba5147ceff54b63a1757937129");
    hex_append(pkt, "16cef1e1381ce3ffdb5b406526f562d3be7ffc07cca295472f00");
}

fn load_mt10_0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "92498342000ff801fb071c120e0c5408014c7fd5f9be87e7716fa5fc7daff4681ed1d2fa27c9f57fa7f27c7f53f1bf372cf51f23d3e68f8e403fb67bdec63a3da6912a3d47d5b545174e9ee16406fde0730b1cedfe2ba7e88e92");
    hex_append(pkt, "3df291a7d0f77a9ce00000000005c97fbe563beb5e428e74bb5c4e0bc802951601e424f0e5c1b5e2e930a5dc6f7741de20d80006d51c8baa3ff57383b59a59762d49d5a0e0c5d1f9796e8da44315ec982d8052add77d83e37036");
    hex_append(pkt, "32f80b21035709a35953442988fd17892cb3fa2f7fa65d8506b5041ae4e1aa9d6510924d99f1fec5151da5b2ba03fdc48dbd64af083cf6cfba34f51a661558fe6c81ae81d67e9ad2c953c627235b5f1d97976bb96e87eddf945b");
    hex_append(pkt, "de5d4d4860d38c674fcc4be4e34a263d590fcb6e122ead044d9a62bb83cbce89fc5f831e423609a7628a5549b86dd9e1d16c092b960ea036ecc9dcc09d13b59ff22621e9eec04e2973be564e073ca64acb2fb5ca1ef9b388907f");
    hex_append(pkt, "ff7e9e816278abc9228d47e2d594b3ce164df3393b94798d6661b5f74f6f15bda54c3138b02e023bb441113988ef4b28385070bb821c9e097715cdfaa3e3f98b472dcdfff400a9f4d2866e86f4a8c2ca60523e108b1aefa71427");
    hex_append(pkt, "0d3241f4867ce3f6b1d804ea6832f5ebfb4756419ce76a081713a8ceb1eaa7aec8d6bd72c3c49cb3764a27c78dcd4bbca3b4841af1f77e14d8603977e45e74bcdeb2583e1dfb213eb68acc15364665758feab8a8271813b3f5e5");
    hex_append(pkt, "cd018ba3f9c85b8001373cd5b801f3b2a17f5ac8f63adcc1c7baa4c7b1077d5b793039edb7fc9ea0a3ec5bf1781b258e72cfb5845ce55cce862bde4731dc11cbbad5d8b578327295b0f4aceaa0a3c2b3714f73572bfaa74369fe");
    hex_append(pkt, "b2fca482badcefaff461f4903fdf93951d43a081803e0b36c3f301383ef6aa149fa0b2a94f23225891b46941beeaf6d143cf507e4ffb25f5581df488d6d6118fe7df1962b0baf1b1f010b33b440280eb51a27ed90d61d646dc00");
    hex_append(pkt, "6da3d5ad89c4a2b18071e595852a1c14c0e97ff336ab00c4e567c400b4b842f91effb7d6671eb81940b98a794a8145acfcb795e51121a717cfd91a0bcc8eeaf6762e1dab4f21377086b0529923c3225e85013284db9dc72cbf2b");
    hex_append(pkt, "b1eea2aa8592d8128c334041070c38432f0a6dd06c181b2c4737d421a081b178b57de75111013c1ad4cb2300eefb2ad7be90d2aa8bf5083cb6998096784272e088316f27f6fff4266d1128abce4b9069762862c54fc701f7d9f8");
    hex_append(pkt, "2c1b054658e81f04dbe1827a01e288e44b90f335da7ebdb25c0c56ae605272fa2565ecd9a61419ae63cfff043c1cef66ca43bd9268642f4c81babf842738635451a8afac136017ee35ff088c9be6d4daf776b7bde8ddfc67c647");
    hex_append(pkt, "2dec4be5a8e30981b91ffae0d7a7996e33c4e075b7378489b17f90e4b43cd6bc9920248d2a2eac843556142e673920f548e566f8c2fa6a3e29fecdcd7e775fa64510677a4885d0e31dcb0816eaef1ae869c0628179f75da3a091");
    hex_append(pkt, "e6fee78fe5629772e42129791cabc26392f924ff39361863a17a146befc778d9e211c3c4525fbb46b053cccef8b1e303fb5c505ed41839c61b7be17a84636387db90402e1c9c71d2d98ad677c9e9779e56d8f81e1f3cbecaba9f");
    hex_append(pkt, "05aff4bfa1fb351f1fcbb6640f7918810803da58b6ea970454dc33ab1fddcf745faf1ae2a36e2edce64bb901cef8e059dd1b03ba016fbdff964e202ead9a2e4d3da388640d3da9406135bba145304e00f92e7394ba31ec027b3f");
    hex_append(pkt, "18b7c14e665210d4e4957619be110785f0c0071fe1dfef12f033221f0dc03caa2ea21b9c23c9a6dc3521651349de800fb3e7ceb701980850f3986f42c771ac88fcd598f1db6f35d4e0193a1a5dc220d95ecd83ce152600f85da0");
    hex_append(pkt, "ce4595df6b3605360eb656e5368e8ce14a184cca7af0dbb7fc23aa20decb6c2ae8ccdf675776f350eab4bb1d545b13cebaefcaac056562e0145d9f1d30b8e8675b41202d4897b800751c37391b4086b2e473a2d04612f30dcf76");
    hex_append(pkt, "2fcec0203e95fc565504237ccd961e4ef5218832d02d946731a61fcff9abd718cfff827af1683d98d6c22c565553da0fd9a3aebe64a56087a81f700f5ffe3a2335cfff1b24dd4de7f725138dc011e3dcd291c8fd34ae36fd86ed");
    hex_append(pkt, "a1161df77f4fa65b02fff3b17de913a5530161137ae50194756bae00be43ebab44b657c1de3cc10ecc48213df177ebbd3a0b0d596fd7c0007c83e7e4c485ef893e46fc757fffffbb065d851f8bb5bbbd8ffc880b122eb1623f9f");
    hex_append(pkt, "a6107ce35ff0d99cb53cdf32a43529a0dedfe4d7173c1940c1915592310f098b1675d3156d983cc436ecb268bf296f9dfc9e2b238aee163430653c40edd3a04d2b04b84d984061d386c9bffffeedf1ffcbbc4fbceaee83303dd4");
    hex_append(pkt, "ce6f3a5efebee3b726703b743334aceb26805cafa9d8402704001c53208bcf680040c26cfe8193626c755aabfd9884c2153ee8eb173a7ec053e42ddbd637edbd6f04507d48c61926a6894cd6e9738c732b6f3a80b1ed8b4e4932");
    hex_append(pkt, "c3f2ec30be5dfeff7db82abd97287b23f76d9e469b0588d652f047b913a53385cab240a5fffda11167227fb8de3e300767a284fb8ed8b7acd5b3614918d77af8d3ac8c09850be6692c18fa260d743796b8ab89e806bb4697cbd8");
    hex_append(pkt, "9c3926075373ecfa2084ce1ecba0e1cbdc419b4e536eade9c6232846444803495fbee218a5029bfcfb923a2bc5c24fbb225ccef00e3e747edf7f2612ea1413b58e882b9a036d10440d40d805745cc9fe7b00c8d414c493462dd9");
    hex_append(pkt, "4e78e3db6ebc2c1f5a39d58f01a29e73391b30b0274f955a86da2b4c737b56da412a60233345d41d6f00dce0b6c3a635a1e70fcd0c33697d6a1581424ee23561a21336940192e5e997f76ce550b36d306f89dc2ed23a69c6edaf");
    hex_append(pkt, "e7a28f05d6e230377115cbc5736d20d818f9bfe3937e9f07cd7a6282afbdc3d6288c007a91d3d7ab7fd67f3834ee51fba502b6e8ef8a512847833efc293d7e4a9c2ace519ee78647172b620ae3edca9d4fe70f416f95d26eb2ea");
    hex_append(pkt, "924a64cac7faef2bd1c2f887d850128ffd595e4941dc214857f17cbd5bddfc53ab27eccdb02b173df94c6d8f75d86d485a9a4a9c4faa03ae1fff97110dcdb7832073f9dbc20397ba6bb1020b50e30659f3c5b0bc2378fa613bbb");
    hex_append(pkt, "a85e989fca78ebfeb5429e9613ce94d973e543e27da255f9743c5184199e196e5cf8546fd32776f77194a9de48403bbb17107a6b8f022f5e24da55d59c6fab2d8215d94b014e3e63572217f916c3a663185f000442a22ef20ed8");
    hex_append(pkt, "60c24cccabce629bd50dd60db7019cb98b9ba8c17c66cb0d80ba9fb7c72281d2cce321621953bfac45918afec1a1c7350073fdf86c7fa0cc088fd8d09f63b9d2fb4bc8b2c5c322665a9f0908a60b4f03c609893631a31a5f0292");
    hex_append(pkt, "5e90cedde269e359e36e6bc28b9cba050de8a906b9705bf9fb01024db6e8ca8314f45c917c999badb7963e4752600dc187ea6431bd923bab51ee0c99faa0bbdb145c65fa8eafe2cdc83de0545adf707b8a4c5dfb5725d33e0bfa");
    hex_append(pkt, "86245471ded006fe23721cc0ab68a7e40b1937722fbc3531f34bf84c6a57fef2f31f5ec9c9660453de9162a6492cdd02c6ebe834f6539ddfbf2d95ea8ea9cc232af8179ff12b122db47e1399503505011f4ad505dcf0ec0ca3ba");
    hex_append(pkt, "7f3c9ec18d7805f8170cb1a0aca2b21b0cd3affb88dff6f8d58fadef7ae9cdc0dfc9d731b5bf691cede5876d27fa3711b652ba463bfe9e472859fbdad2461f99d050305855021a5b0f36e97a1764e6c41cb3dbfba90d98768079");
    hex_append(pkt, "0c238d83da6edd558d5091d44a568448423edfe8b6580aa798751fdcf5cb1aab724e5484fbf2589d6c4edb81506e05627b0d63d07fe831a4cb9a27fb743653ea17f02b8a9866caaecba04e8c57cb6b51d8054dfc449918ffffba");
    hex_append(pkt, "a602834119f3d16deebc71fce7c5d4e1f467fd6980049e97e632007a60a2ba8c85b33fc212ebfdf82bfa2c80d498d55ec6cc0d28e416c65f819b6cae5cab1fef62f9c2e5b6e7b23fed31629d520a1300");
}

fn load_mt10_1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "96004092f0715404003276865b29526f976022b2d4011a6f6945267e2810efc29d28000000009e7f4a033ff4645b4708db6752c12f73df74e4023e270fab50225826edf2a6d1096563c457fc680301256b1b51be3616907ffb1a");
    hex_append(pkt, "a1505915d161cf6689470693586f25f2df925f3e114d243b1fe68d01954951d0b577b2319bde220300e823875a07ddafac49775416d14176f47f484a18c9203ac7bd3302f6c5d521586ed392f450206aa7764f78e4a864e94416");
    hex_append(pkt, "b17d8651d0a81eaec1827e68c2b31e4f807ee838e87aaacae2b10128f123cba1ff35d8efc39aab6db28789c3f50e0f6f63ccfaebf84361cc17ad66b2072c57961408842d22ea264c49d26a00ada44dce16b91f678c52ad8f011c");
    hex_append(pkt, "603c3f78d065b76196581f995bb1281db439d54f761a9db6aef865911cb77660b0353858d93686278216dbfda68f40fa5fb31747e4e8ef805c1d1973848fd647bdde8054569612f09dfef0042d7e9f242c475b2ac6fc5db9c7a4");
    hex_append(pkt, "2fb15a6d1d9c56e351a9f4e48dc1678bed49a1f68f0439dd048ee95f851f18f0983685172aef235455074764b42bbd18a34b3890bca12eb4f2ec42c060a80390da6c5be6a49589ff01286608c91e18e76984e20d0f752720d7bc");
    hex_append(pkt, "715be758d3bdbac46e5e89e476692ae080");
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

var g_sdec: kometa_video::Vp9Decoder  = kometa_video::Vp9Decoder {};
var g_swrk: kometa_video::Vp9TileWork = kometa_video::Vp9TileWork {};
var g_sfrm: kometa_video::VideoFrame  = kometa_video::VideoFrame { .. };

var g_mdec: kometa_video::Vp9Decoder  = kometa_video::Vp9Decoder {};
var g_mwrk: kometa_video::Vp9TileWork = kometa_video::Vp9TileWork {};
var g_mfrm: kometa_video::VideoFrame  = kometa_video::VideoFrame { .. };

fn check_mt_pair(n_workers: i64, p0: const u8[:], p1: const u8[:], exp_w: i64, exp_h: i64, exp_bd: i32) {
    kometa_video::vp9_init(g_sdec, g_swrk);
    kometa_video::vp9_init(g_mdec, g_mwrk);
    var pool = kometa_av1_mt::Vp9MtPool {};
    kometa_av1_mt::vp9_mt_init(pool, n_workers);

    assert(kometa_video::vp9_decode_packet(g_sdec, g_swrk, p0, g_sfrm) == kometa_video::VideoError.Ok);
    assert(kometa_av1_mt::vp9_mt_decode_packet(pool, g_mdec, g_mwrk, p0, g_mfrm) == kometa_video::VideoError.Ok);
    assert(g_sfrm.width == exp_w && g_sfrm.height == exp_h && g_sfrm.bit_depth == exp_bd);
    assert(frames_equal(g_sfrm, g_mfrm));

    assert(kometa_video::vp9_decode_packet(g_sdec, g_swrk, p1, g_sfrm) == kometa_video::VideoError.Ok);
    assert(kometa_av1_mt::vp9_mt_decode_packet(pool, g_mdec, g_mwrk, p1, g_mfrm) == kometa_video::VideoError.Ok);
    assert(frames_equal(g_sfrm, g_mfrm));

    kometa_av1_mt::vp9_mt_shutdown(pool);
    assert(pool.num_workers == 0);
}

fn main() {
    var p8_0:  u8[>..] = [];
    var p8_1:  u8[>..] = [];
    var p10_0: u8[>..] = [];
    var p10_1: u8[>..] = [];
    load_mt8_0(p8_0);
    load_mt8_1(p8_1);
    load_mt10_0(p10_0);
    load_mt10_1(p10_1);

    check_mt_pair(1, p8_0[..], p8_1[..], 512, 64, 8);
    check_mt_pair(2, p8_0[..], p8_1[..], 512, 64, 8);
    check_mt_pair(4, p8_0[..], p8_1[..], 512, 64, 8);
    check_mt_pair(1, p10_0[..], p10_1[..], 512, 64, 10);
    check_mt_pair(4, p10_0[..], p10_1[..], 512, 64, 10);

    var empty_pool = kometa_av1_mt::Vp9MtPool {};
    const EMPTY: u8[0] = [];
    assert(kometa_av1_mt::vp9_mt_decode_packet(empty_pool, g_mdec, g_mwrk, EMPTY[..], g_mfrm) == kometa_video::VideoError.CorruptedBitstream);
    print("codec vp9 mt tests ok\n");
}
