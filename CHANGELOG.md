# Changelog

## [0.2.0](https://github.com/Lemon4ksan/kometa-tv/compare/v0.1.0...v0.2.0) (2026-12-25)


### Features

* add stage/ vertical slice, logbook docs, AGENTS.md, and harness fixes ([#2](https://github.com/Lemon4ksan/kometa-tv/issues/2)) ([75b9a16](https://github.com/Lemon4ksan/kometa-tv/commit/75b9a16a69134634dea163214977f63c57820158))


### Bug Fixes

* **shim:** hold g_h264_mt_lock in ktv_h264_mt_bind_dpb ([#3](https://github.com/Lemon4ksan/kometa-tv/issues/3)) ([65727d2](https://github.com/Lemon4ksan/kometa-tv/commit/65727d2a8d45a57184667504aa3ce22d351cb4b9))


### Performance Improvements

* **codecs,mt:** safe 1080p optimizations across H.264, VP8, VP9, and AV1 ([#6](https://github.com/Lemon4ksan/kometa-tv/issues/6)) ([bf35b0a](https://github.com/Lemon4ksan/kometa-tv/commit/bf35b0a8f8375586d43ee9b607779b42478ea252))

## 0.1.0 (2026-12-16)


### Features

* **api,hygiene:** polish Goose embedder ergonomics, migrate etch import, prune dead helpers, update README ([b2746b2](https://github.com/Lemon4ksan/kometa-tv/commit/b2746b2054acb4fa448bdfa651e13b2fb26418e8))
* **app:** add zero-XML DisplayList HUD and distributable kometa-tv player ([fd74cf8](https://github.com/Lemon4ksan/kometa-tv/commit/fd74cf84fcbe06f70216139ee61a0dfd4abbae34))
* **av,app:** decode video in worker thread with keyframe cache and instant seek ([701a592](https://github.com/Lemon4ksan/kometa-tv/commit/701a59253a513f5784d0ce93766ab7378ff57c13))
* **av,render,ui,app:** add GIF, APNG, and animated WebP playback and seeking ([79fc23e](https://github.com/Lemon4ksan/kometa-tv/commit/79fc23e97307eb89c86f727f311049d3d480d887))
* **av,ui,app:** add speed control, frame-stepping, playlist, SRT/VTT subtitles, OSD, and mpv hotkeys ([dc14fd6](https://github.com/Lemon4ksan/kometa-tv/commit/dc14fd696733a2d81e15944a5105282a543224d0))
* **av,ui,app:** add telemetry ring buffer, CSV/JSON export, and Ctrl+E/Ctrl+Shift+E shortcuts ([2e5d165](https://github.com/Lemon4ksan/kometa-tv/commit/2e5d16530539e6d947917394ff18653d679f772d))
* **av,ui,app:** isolate video errors and redesign frosted HUD with SDF icons ([bc11a28](https://github.com/Lemon4ksan/kometa-tv/commit/bc11a2870277410446173c61a47090b57cc73c40))
* **av1,render,mt:** add 10-bit AV1, grain chroma fix, SIMD kernels, and opt-in MT tile pool ([b5c3551](https://github.com/Lemon4ksan/kometa-tv/commit/b5c3551f7c7eb2b9cb0a7a63d451992b7a2167a1))
* **av:** add Sans-IO master A/V clock and frame pacing ([afb279f](https://github.com/Lemon4ksan/kometa-tv/commit/afb279f91063e99c0670585bbda1cd1d1e8aefac))
* **av:** implement pull-based Sans-IO AvSession video+audio tandem ([6d3bf6d](https://github.com/Lemon4ksan/kometa-tv/commit/6d3bf6d05192150cc432dc371532d3e66afd1050))
* **brand,win32,ui:** adopt Concept 1C Heavy Monolith K icon across SVG/ICO/Win32/HUD and bump version to 0.2.0 ([c68a2d8](https://github.com/Lemon4ksan/kometa-tv/commit/c68a2d81d095f536ab7da7ce389108defc28cf9a))
* **codec,av,ui,app:** add video signal scopes, bitstream MV/QP/block inspector, and kometa-fm audio DSP analyzer ([38bf475](https://github.com/Lemon4ksan/kometa-tv/commit/38bf475c05bb6fed67273849e08ca78d570a1e98))
* **codec,render:** add DEFLATE/GIF/VP8L/AV1-grain decoders, 10-bit render, and VP8/VP9/AV1 fixes ([d6a4634](https://github.com/Lemon4ksan/kometa-tv/commit/d6a46343a3895576edd1d96945310a2af2d61f79))
* **codec,render:** add HDR10 PQ/HLG tone mapping, VP9 10-bit profiles 2/3, and H.264 CAVLC B-slices ([3b1dede](https://github.com/Lemon4ksan/kometa-tv/commit/3b1dede10b591964ac2aa5c919f4690575fcaa4d))
* **codec:** add full RFC 6386 VP8 frame decoder and CLI diff runner ([bd2f17f](https://github.com/Lemon4ksan/kometa-tv/commit/bd2f17f26e57c6a22590612586ac486bf20fc705))
* **codec:** add H.264 CAVLC residual block decoder and nC derivation ([741c136](https://github.com/Lemon4ksan/kometa-tv/commit/741c13606ef503826ae55149488d32fedfbce3df))
* **codec:** add H.264 DPB, POC calculation, L0 reordering, and patent notice ([1e310e7](https://github.com/Lemon4ksan/kometa-tv/commit/1e310e7e77ecc79c0057c6edabc6938005f19815))
* **codec:** add H.264 frame context and CAVLC residual decoder ([2547fec](https://github.com/Lemon4ksan/kometa-tv/commit/2547fec851b2c4fd45fb455f00e61bae3ab99d1c))
* **codec:** add H.264 High Profile 8x8 transform, scaling lists, and DPB fixes ([c0a32c3](https://github.com/Lemon4ksan/kometa-tv/commit/c0a32c38ace64f013e0fbdd50c31a058dfc84eea))
* **codec:** add H.264 in-loop deblocking filter ([6670319](https://github.com/Lemon4ksan/kometa-tv/commit/66703190301bea6d1131913398ee21f4cf1d4c5d))
* **codec:** add H.264 quarter-pel luma, chroma MC, and MV prediction ([425261d](https://github.com/Lemon4ksan/kometa-tv/commit/425261d3e40df7d8c5e7050a7d0c891c893c6260))
* **codec:** add H.264 RBSP bit reader, Exp-Golomb, and Annex-B/AVCC NAL splitters ([9d09575](https://github.com/Lemon4ksan/kometa-tv/commit/9d09575ae22673616600c4dcff6ed508e0155a5f))
* **codec:** add H.264 spatial intra prediction for 4x4, 16x16, and chroma 8x8 ([9d0f0d5](https://github.com/Lemon4ksan/kometa-tv/commit/9d0f0d58223051acd28e2d822269b3a1e6f8f982))
* **codec:** add H.264 spec tables, dequantization, Hadamard, and 4x4 IDCT ([873389e](https://github.com/Lemon4ksan/kometa-tv/commit/873389e9a42f632cb2f17b748f80ff135cad5850))
* **codec:** add H.264 SPS, PPS, and slice header parser ([15102d3](https://github.com/Lemon4ksan/kometa-tv/commit/15102d3550658e9ce1df6e4009cbc6bb0570aef4))
* **codec:** add RFC 6386 VP8 16x16, 8x8, and 4x4 intra prediction ([3b6503d](https://github.com/Lemon4ksan/kometa-tv/commit/3b6503d5414126395584bb2b0f172666c9182805))
* **codec:** add RFC 6386 VP8 4x4 IDCT and Walsh-Hadamard transforms ([514fe7d](https://github.com/Lemon4ksan/kometa-tv/commit/514fe7d9ef93366711188c71787002f8b5f454ad))
* **codec:** add RFC 6386 VP8 boolean arithmetic decoder and tree reader ([32f6e30](https://github.com/Lemon4ksan/kometa-tv/commit/32f6e30c6af8ae94cef1fbe56d9b48b6159cbaea))
* **codec:** add RFC 6386 VP8 constant probability, quant, and filter tables ([496fde7](https://github.com/Lemon4ksan/kometa-tv/commit/496fde7982a7c55fc6a1c4f50a0774bd2ebe8e0a))
* **codec:** add RFC 6386 VP8 motion compensation and border emulation ([f943155](https://github.com/Lemon4ksan/kometa-tv/commit/f943155738974db10082a95be40ba66859364745))
* **codec:** add RFC 6386 VP8 normal and simple deblocking loop filter ([1ccd4c2](https://github.com/Lemon4ksan/kometa-tv/commit/1ccd4c2ab27d53fb29ef29858d2f2ff75f67e866))
* **media,av,oracle:** add full Matroska Cues/lacing, animated GIF/APNG/WebP, and 51-case oracle ([97c497c](https://github.com/Lemon4ksan/kometa-tv/commit/97c497cda229df62abff64d8d35a8a97f57c3a43))
* **media,av,ui:** add chapter markers, multi-audio track switching, and Wave 2 EffCC cleanup ([3b73478](https://github.com/Lemon4ksan/kometa-tv/commit/3b73478e20c435abb90c0ed098a6ad03d51a6af5))
* **media:** add EBML float duration, WebM window reset, and MP4 moov-at-offset helpers ([d6b1908](https://github.com/Lemon4ksan/kometa-tv/commit/d6b1908ce37f84424707793b92ef67262888d84f))
* **media:** add EBML VINT scalar and element reader ([689a3fc](https://github.com/Lemon4ksan/kometa-tv/commit/689a3fc38106346776590c973b7a8e7195fb7067))
* **media:** add ISO BMFF MP4 and fMP4 video-track demuxer ([bc458fa](https://github.com/Lemon4ksan/kometa-tv/commit/bc458fa27a12a172cc8f9168c0dc15529dd5b5dc))
* **media:** add video packet types and IVF container demuxer ([9f8a647](https://github.com/Lemon4ksan/kometa-tv/commit/9f8a64754c69235c790490f8ec62f5c9db102a64))
* **media:** add WebM and Matroska video-track demuxer ([5348d03](https://github.com/Lemon4ksan/kometa-tv/commit/5348d03c3d417ad315358a4a712c2043096d36d4))
* **render:** add VideoFrame and Q14 YUV-to-RGBA8/BGRA8 converter ([216aa22](https://github.com/Lemon4ksan/kometa-tv/commit/216aa2201d3df0521ef4ee903e4801b728f6f5b3))
* **ui,av,app:** polish desktop HUD, add PNG screenshots, Ctrl+C frame copy, prefs persistence, and CLI flags ([495e4fd](https://github.com/Lemon4ksan/kometa-tv/commit/495e4fd60a121060437fccc47081084145e59f20))
* **ui,av,media,app:** add empty landing screen, Ctrl+O, A-B loop, transforms, resume, and MKV track inspection ([49a0608](https://github.com/Lemon4ksan/kometa-tv/commit/49a060869a199d27148fd2e356d47b020a5aecd6))


### Bug Fixes

* **ci,shim:** guard AV1 AVX2 for arm64 and fix av_session_test timeout ([bd9f508](https://github.com/Lemon4ksan/kometa-tv/commit/bd9f508c54c839b968d904b0b14c00a6d47710e8))
* **ci,shim:** guard POSIX unused param, enforce LF line endings ([690f11f](https://github.com/Lemon4ksan/kometa-tv/commit/690f11f941cc2fa887c4993828bfc9f0e2ff7a67))
* **ci:** pass full clutch path to GOOSE_CC on Unix ([4a950b0](https://github.com/Lemon4ksan/kometa-tv/commit/4a950b0779a7e245d88c47647f97c548c96cf643))
* **shim:** guard remaining VP8/VP9 x86 intrinsics for arm64 ([ee111ac](https://github.com/Lemon4ksan/kometa-tv/commit/ee111acf5b9483310b00014d8107f220dd36ed63))
* **shim:** guard x86-only ktv_vp9_unit_taps helper ([266038b](https://github.com/Lemon4ksan/kometa-tv/commit/266038b43e9cceff1fe9a19debcc1b7aa38b64a7))
* **ui,app:** clamp EOS clock, add replay and compact loop/speed buttons, remaining time, screenshot, and help overlay ([e041dd6](https://github.com/Lemon4ksan/kometa-tv/commit/e041dd6b81285b348ef53613dd302928babef281))


### Performance Improvements

* **av,app:** coalesce seek scrubbing with keyframe preview and non-ref preroll skip ([da75753](https://github.com/Lemon4ksan/kometa-tv/commit/da75753bbdc6665f289872ede5804f085966297c))
* **av,player,app:** add skip-export preroll, Sans-IO 128 MiB H.264 checkpoint cache, and click-vs-drag scrub ([e6143b2](https://github.com/Lemon4ksan/kometa-tv/commit/e6143b28a7b0fee5da608a68e8536871a3913d35))
* **codec,bench:** add Wave 1 entropy optimizations and 1080p benchmark harness ([268ec8a](https://github.com/Lemon4ksan/kometa-tv/commit/268ec8aa623d6fe9e34e404315fe757c00264732))
* **codec,render,av,app:** clear all 19 compiler smells, wire AV1 tile pool, and cut per-frame RGBA copies ([3c1e4c9](https://github.com/Lemon4ksan/kometa-tv/commit/3c1e4c9290a089449b940ae00b042fe4a32126ca))
* **codec,render:** optimize H.264 B_Direct/chroma/deblock and YUV-&gt;RGBA conversion ([9c9c3db](https://github.com/Lemon4ksan/kometa-tv/commit/9c9c3db7d5a35a740a1a91eda6cf2740cb61209f))
* **codec:** eliminate H.264 kept BCE checks, alloc churn, and AVCC hang bug ([7761da2](https://github.com/Lemon4ksan/kometa-tv/commit/7761da20b72d228911f9d110b0a7958aeadbfe13))
* **codec:** fold H264CabacMbCtx, cache CABAC QP init, add defer_export, optimize deblock/dpb ([2264736](https://github.com/Lemon4ksan/kometa-tv/commit/2264736f4e224ea3bf1ec0d670c0cebcf36d3d07))
* **codecs,mt:** Wave D+E SIMD/MT kernels, UBSan safety tests, and -mno-avx hardening ([0c95d27](https://github.com/Lemon4ksan/kometa-tv/commit/0c95d27a7b9570ae8834b8cb7de81d6a9ad1ff2f))
* **mt:** optimize AV1/VP9 scaling, add H.264 B-frame MT, and wire MT into player ([52c0f22](https://github.com/Lemon4ksan/kometa-tv/commit/52c0f22eccca755d287f4bcde512ed1f98b49538))
* **simd,h264,av1:** add Wave 3 H.264/AV1 AVX2 SIMD, zero-copy av1_mt, and -O3 C flags ([d2aec8f](https://github.com/Lemon4ksan/kometa-tv/commit/d2aec8fab30fbe654047e3e255e7421a7d416236))
* **simd,render,vp8,vp9:** add C11 AVX2 YUV/HDR10/VP8/VP9 kernels and VP9 tile-MT ([86c9824](https://github.com/Lemon4ksan/kometa-tv/commit/86c9824a6b53fe5813a001bceb5d99d252d0094d))
