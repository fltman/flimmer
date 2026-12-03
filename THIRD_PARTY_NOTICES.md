# Third-party notices

Flimmer (this repository: the native macOS app and its `SparkKit` package) is released under the
MIT license, see [LICENSE](LICENSE). This file lists what in it comes from someone else. The app
shows it under **Hjälp > Licenser**, together with the licence texts that are in the bundle.

Nothing here is legal advice, and none of it has been reviewed by a lawyer.

## Short version

A released Flimmer ships:

| What | Where in `Flimmer.app/Contents` | Licence |
|---|---|---|
| [Sparkle](https://sparkle-project.org) 2.10.1, the update framework, with the small components it bundles | `Frameworks/Sparkle.framework` | MIT (and BSD 2-clause, zlib) |
| [Node.js](https://nodejs.org) 26.13.1, the runtime of the local helper, with the libraries built into it (V8, libuv, OpenSSL, ICU, zlib and others) | `Helpers/node` | MIT, and the licences in its LICENSE file |
| [ffmpeg](https://ffmpeg.org) 8.1.3 and ffprobe, an LGPL build from the official source | `Helpers/ffmpeg`, `Helpers/ffprobe` | LGPL 2.1 or later |
| The Flimmer server ([flimmer-server](https://github.com/fltman/flimmer-server)), which the helper runs | `Resources/server/dist` | MIT |
| The npm packages the server needs (the generated list below), among them [PGlite](https://pglite.dev) (PostgreSQL as WebAssembly) | `Resources/server/node_modules` | MIT, ISC, BSD, Apache-2.0 and others, each named below |
| [libvips](https://www.libvips.org) 8.17.3 with the libraries built into it, as shipped by `sharp` | `Resources/server/node_modules/@img/sharp-libvips-darwin-arm64` | LGPL 3.0 or later as a whole |
| cairo, pango, GLib, librsvg and the other 26 libraries `canvas` loads | `Resources/server/node_modules/canvas/build/Release` | LGPL 2.1 or later, LGPL 2.0 or later, MIT, BSD and others, each named below |
| Skia m140 with the libraries built into it, in `@napi-rs/canvas` | `Resources/server/node_modules/@napi-rs/canvas-darwin-arm64` | BSD 3-clause, and the licences named below |

Everything else in the app is built only on Apple's own system frameworks, which are part of
macOS and are not redistributed. There are no third-party fonts or other assets in the app
itself (pdf.js carries fonts and colour profiles of its own, listed below). **Nothing under the
GPL or AGPL ships**, and no package is without a stated licence; `Tools/release.sh` stops if that
ever changes (`Tools/third-party-notices.mjs --check`).

Licence texts in the bundle: every npm package keeps its own licence file beside it;
`Resources/licenses/` has ffmpeg's LGPL 2.1 text and build description, Node.js's LICENSE, the
texts in [Licenses/](Licenses) (LGPL 2.0, 2.1 and 3.0, the GPL 3.0 that the LGPL 3.0 refers
to, MPL 1.1, Apache 2.0), and in `Resources/licenses/native/` the licence files of the native
libraries of `canvas` and of Skia ([Licenses/native/](Licenses/native), 29 files and a note
on where each text comes from; `NATIVE-LIBRARIES.txt` is all of them in one document).

**Who offers the source.** For everything here that is under the LGPL (ffmpeg; the LGPL
libraries of `canvas`; libvips and the LGPL libraries in it), the source is published beside
each download of Flimmer and is sent on request for three years, by **Brattoo AB**, the
company that signs the app. For Flimmer 0.9.0 and 0.9.1 the files are at
[flimmer.brattoo.com/releases/lgpl-sources/](https://flimmer.brattoo.com/releases/lgpl-sources/),
beside the DMG and the zip under `https://flimmer.brattoo.com/releases/`; each file is named
under "Source code of the LGPL parts: the published files" below. To ask for the source, open
an issue at [github.com/fltman/flimmer](https://github.com/fltman/flimmer). The details are
under each heading below.

Two acknowledgements that the licences ask for in a product's documentation: this software is
based in part on the work of the Independent JPEG Group; and portions of this software are
copyright © The FreeType Project (www.freetype.org), all rights reserved.

## What was checked

- **Package dependencies of the app.** `project.yml` (XcodeGen) declares no Swift packages,
  Carthage or CocoaPods dependencies; its one binary dependency is
  `Vendor/Sparkle/Sparkle.xcframework`, which `Tools/build-sparkle.sh` builds from Sparkle's
  source (tag 2.10.1, commit `ab7d71291238df6e0492143b120c9b696a35f603`) and which is not
  committed. `Packages/SparkKit/Package.swift` has no `dependencies`: **the app uses no
  third-party Swift packages.** Apart from `Sparkle` (imported only by
  `App/Sources/Settings/AppUpdater.swift`), the app and `SparkKit` import only Apple
  frameworks: Foundation, SwiftUI, AppKit, Observation, CoreGraphics, CoreText, QuartzCore, ImageIO, UniformTypeIdentifiers, AVFoundation, AVKit,
  SceneKit, Metal, simd, Charts, CryptoKit, Security, Network and os. Tests use Swift Testing
  and XCTest.
- **Bundled resources of the app.** `App/Resources` holds only the asset catalog: the app icon
  and the accent colour. The icon (also in `docs/icon`) is the author's own artwork from his
  shared icon set. There are no bundled fonts, sounds, 3D models or images from others; the
  app uses the system fonts.
- **Code adapted from others.** None. Readers for open formats are written in house from the
  public specifications, without copied code:
  - the glTF 2.0 reader (`SparkKit/Production/GLTF.swift`), from the Khronos glTF 2.0
    specification;
  - the screenplay handling, which follows the plain-text Fountain screenplay conventions.

  A search of the sources for "adapted", "ported", "license", "copyright" and similar found no
  third-party code.
- **The local helper.** Everything in `Contents/Helpers` and `Contents/Resources/server` of a
  release bundle: the npm packages are listed by a script from the payload itself
  (`Tools/third-party-notices.mjs`, which reads every `package.json`), and the native libraries
  were listed from the files in the payload (`find`, `otool -L`, `strings`). What could not be
  verified is said where it applies.

## Sparkle (in the app)

[Sparkle](https://github.com/sparkle-project/Sparkle) 2.10.1 is embedded in the app as
`Flimmer.app/Contents/Frameworks/Sparkle.framework`, with its helpers `Autoupdate`,
`Updater.app` and the `Installer` and `Downloader` XPC services. It is built from source by
`Tools/build-sparkle.sh`, unmodified except for the architectures (arm64 + arm64e). Its command-
line tools `generate_keys`, `sign_update` and `generate_appcast` are used by `Tools/release.sh`
on the developer's Mac and are not shipped.

Sparkle is MIT licensed. Its LICENSE file also lists the third-party code it bundles, each under
its own license:

| Component | In Sparkle | License |
|---|---|---|
| bsdiff 4.3 (Colin Percival): `bsdiff.c`, `bspatch.c` | delta updates (`Vendor/bsdiff`) | BSD 2-clause |
| sais-lite 2010/08/07 (Yuta Mori): `sais.c`, `sais.h` | delta updates (`Vendor/bsdiff`) | MIT |
| Ed25519 (Orson Peters, [orlp/ed25519](https://github.com/orlp/ed25519)) | EdDSA update signatures (`Vendor/ed25519-sparkle`) | zlib |
| `SUSignatureVerifier.m` (Mark Hamlin) | signature checks (`Autoupdate`) | BSD 2-clause |

Sparkle's LICENSE, verbatim from the 2.10.1 source:

```text
Copyright (c) 2006-2013 Andy Matuschak.
Copyright (c) 2009-2013 Elgato Systems GmbH.
Copyright (c) 2011-2014 Kornel Lesiński.
Copyright (c) 2015-2017 Mayur Pawashe.
Copyright (c) 2014 C.W. Betts.
Copyright (c) 2014 Petroules Corporation.
Copyright (c) 2014 Big Nerd Ranch.
All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

=================
EXTERNAL LICENSES
=================

bspatch.c and bsdiff.c, from bsdiff 4.3 <http://www.daemonology.net/bsdiff/>:

Copyright 2003-2005 Colin Percival
All rights reserved

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions 
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.

--

sais.c and sais.h, from sais-lite (2010/08/07) <https://sites.google.com/site/yuta256/sais>:

The sais-lite copyright is as follows:

Copyright (c) 2008-2010 Yuta Mori All Rights Reserved.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation
files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.

--

Portable C implementation of Ed25519, from https://github.com/orlp/ed25519

Copyright (c) 2015 Orson Peters <orsonpeters@gmail.com>

This software is provided 'as-is', without any express or implied warranty. In no event will the
authors be held liable for any damages arising from the use of this software.

Permission is granted to anyone to use this software for any purpose, including commercial
applications, and to alter it and redistribute it freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not claim that you wrote the
   original software. If you use this software in a product, an acknowledgment in the product
   documentation would be appreciated but is not required.

2. Altered source versions must be plainly marked as such, and must not be misrepresented as
   being the original software.

3. This notice may not be removed or altered from any source distribution.

--

SUSignatureVerifier.m:

Copyright (c) 2011 Mark Hamlin.

All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
```

## The local helper (standalone mode)

Flimmer can work without a separate server: the app then starts the Flimmer server as a helper
process on the Mac. A released Flimmer bundles what that needs. `Tools/release.sh` puts it
together from pinned, verified sources and signs each binary.

### ffmpeg and ffprobe

- **What:** `Contents/Helpers/ffmpeg` and `Contents/Helpers/ffprobe`, version **8.1.3**, built by
  `Tools/build-ffmpeg.sh` from the unmodified official release tarball
  `https://ffmpeg.org/releases/ffmpeg-8.1.3.tar.xz` (SHA-256
  `7138d28c96d9d3e3af4ee3d8cad72741f8ffb40da90c1112235dea3ecd3178a3`, release signature by
  ffmpeg's release key `FCF986EA15E6E293A5644F10B4322F04D67658D8`, both checked by the script).
- **Licence:** GNU Lesser General Public License, **version 2.1 or later**. The build has no GPL
  parts, no version 3 parts and nothing "nonfree" (`--disable-gpl --disable-version3
  --disable-nonfree`), and no external libraries (`--disable-autodetect`; the system's own
  zlib, VideoToolbox and AudioToolbox are used, which are part of macOS). The licence text is
  in the bundle as `Contents/Resources/licenses/ffmpeg/COPYING.LGPLv2.1` and here as
  [Licenses/LGPL-2.1.txt](Licenses/LGPL-2.1.txt).
- **Source, and the offer of it.** The source is exactly the tarball above; Flimmer changes
  nothing in it. It is available from ffmpeg.org at that address, and **Brattoo AB**, the
  company that signs Flimmer, publishes the same tarball beside each download of Flimmer
  that contains these binaries: for 0.9.0 and 0.9.1,
  `https://flimmer.brattoo.com/releases/lgpl-sources/ffmpeg-8.1.3.tar.xz`, with its release
  signature `ffmpeg-8.1.3.tar.xz.asc` beside it. In addition, for three years from each such release,
  Brattoo AB will send the same source to anyone who asks (an issue at
  [github.com/fltman/flimmer](https://github.com/fltman/flimmer), or the contact on
  [flimmer.brattoo.com](https://flimmer.brattoo.com)), for no more than the cost of sending it.
- **Using your own ffmpeg (what the LGPL calls relinking).** ffmpeg and ffprobe are **separate
  programs** that Flimmer's helper starts as processes and talks to through command-line
  arguments and files. Nothing of ffmpeg is linked into Flimmer, into the helper or into any
  library of theirs, so the LGPL's conditions on works that link to the library apply to the
  two programs alone, and they are distributed with their source and build instructions. The
  programs are statically linked from ffmpeg's own libraries (libavcodec, libavformat and so
  on, all LGPL, all from the same tarball), which is why there are no library files to swap;
  to run a modified ffmpeg, build one (`Tools/build-ffmpeg.sh` is the complete recipe: change
  the source or the lists in the script, run it) and replace the two files in the app bundle,
  then sign the bundle again with your own identity (`codesign`), since macOS refuses a changed
  bundle under the original signature. A Flimmer that is connected to a server uses the
  server's own ffmpeg and none of this applies.
- **The configure line** (also in the bundle, `Contents/Resources/licenses/ffmpeg/BUILD.txt`,
  with the full lists):

  ```text
  configure --arch=arm64 --target-os=darwin --cc=clang --enable-cross-compile --extra-cflags=-arch\ arm64\ -mmacosx-version-min=27.0 --extra-ldflags=-arch\ arm64\ -mmacosx-version-min=27.0 --extra-version=flimmer-lgpl --disable-gpl --disable-nonfree --disable-version3 --disable-autodetect --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-static --disable-shared --disable-doc --disable-debug --disable-ffplay --disable-network --disable-encoders --disable-decoders --disable-hwaccels --disable-muxers --disable-demuxers --disable-filters --disable-protocols --disable-devices --disable-encoder=aac --enable-encoder=h264_videotoolbox,hevc_videotoolbox,aac_at,prores_ks,pcm_s16le,pcm_s24le,pcm_f32le,png,mjpeg,rawvideo,wrapped_avframe --enable-decoder=h264,hevc,vp8,vp9,mpeg4,prores,mjpeg,png,webp,gif,bmp,tiff,rawvideo,wrapped_avframe,aac,aac_latm,mp3,mp3float,flac,vorbis,opus,alac,pcm_\*,adpcm_ima_wav,adpcm_ms,adpcm_ima_qt --enable-demuxer=mov,matroska,avi,wav,w64,mp3,flac,aiff,ogg,aac,caf,gif,image2,image2pipe,image_png_pipe,image_jpeg_pipe,image_webp_pipe,image_bmp_pipe,image_tiff_pipe,image_gif_pipe,yuv4mpegpipe --enable-muxer=mov,mp4,wav,image2,image2pipe,null,md5,framemd5,yuv4mpegpipe,rawvideo,pcm_s16le --enable-filter=scale,pad,setsar,fps,tpad,trim,setpts,format,concat,color,null,copy,crop,transpose,hflip,vflip,rotate,atrim,asetpts,afade,adelay,volume,amix,acopy,aresample,apad,anull,aformat,testsrc2,sine,anullsrc --enable-protocol=file,pipe --enable-indev=lavfi
  ```

- **What the build contains.** Everything not listed is disabled.

  | | |
  |---|---|
  | Encoders (11) | `h264_videotoolbox`, `hevc_videotoolbox`, `mjpeg`, `png`, `prores_ks`, `rawvideo`, `wrapped_avframe`, `aac_at`, `pcm_f32le`, `pcm_s16le`, `pcm_s24le` |
  | Decoders (63) | `bmp`, `gif`, `h263`, `h264`, `hevc`, `mjpeg`, `mpeg4`, `png`, `prores`, `rawvideo`, `tiff`, `vp8`, `vp9`, `webp`, `wrapped_avframe`, `aac`, `aac_latm`, `adpcm_ima_qt`, `adpcm_ima_wav`, `adpcm_ms`, `alac`, `flac`, `mp3float`, `mp3`, `opus`, `pcm_alaw`, `pcm_alaw_at`, `pcm_bluray`, `pcm_dvd`, `pcm_f16le`, `pcm_f24le`, `pcm_f32be`, `pcm_f32le`, `pcm_f64be`, `pcm_f64le`, `pcm_lxf`, `pcm_mulaw`, `pcm_mulaw_at`, `pcm_s16be`, `pcm_s16be_planar`, `pcm_s16le`, `pcm_s16le_planar`, `pcm_s24be`, `pcm_s24daud`, `pcm_s24le`, `pcm_s24le_planar`, `pcm_s32be`, `pcm_s32le`, `pcm_s32le_planar`, `pcm_s64be`, `pcm_s64le`, `pcm_s8`, `pcm_s8_planar`, `pcm_sga`, `pcm_u16be`, `pcm_u16le`, `pcm_u24be`, `pcm_u24le`, `pcm_u32be`, `pcm_u32le`, `pcm_u8`, `pcm_vidc`, `vorbis` |
  | Muxers (11) | `framemd5`, `image2`, `image2pipe`, `md5`, `mov`, `mp4`, `null`, `rawvideo`, `s16le`, `wav`, `yuv4mpegpipe` |
  | Demuxers (22) | `aac`, `aiff`, `avi`, `bmp_pipe`, `caf`, `flac`, `gif`, `gif_pipe`, `image2`, `image2pipe`, `jpeg_pipe`, `lavfi`, `matroska,webm`, `mov,mp4,m4a,3gp,3g2,mj2`, `mp3`, `ogg`, `png_pipe`, `tiff_pipe`, `w64`, `wav`, `webp_pipe`, `yuv4mpegpipe` |
  | Filters (35) | `acopy`, `adelay`, `afade`, `aformat`, `amix`, `anull`, `apad`, `aresample`, `asetpts`, `atrim`, `volume`, `anullsrc`, `sine`, `copy`, `crop`, `format`, `fps`, `hflip`, `null`, `pad`, `rotate`, `scale`, `setpts`, `setsar`, `tpad`, `transpose`, `trim`, `vflip`, `color`, `testsrc2`, `concat`, `abuffer`, `buffer`, `abuffersink`, `buffersink` |
  | Protocols | `file`, `pipe` (no network) |
  | Libraries it loads | `/usr/lib/libSystem.B.dylib`, `/usr/lib/libz.1.dylib`, `AudioToolbox`, `VideoToolbox`, `CoreFoundation`, `CoreMedia`, `CoreVideo`, `CoreServices` |

- **Patent-encumbered formats, said plainly.**
  - **Encoding** H.264, HEVC and AAC is done by macOS, not by ffmpeg: `h264_videotoolbox`,
    `hevc_videotoolbox` (VideoToolbox) and `aac_at` (AudioToolbox) hand the frames to the
    system's encoders. The build has **no software encoder of its own** for those formats: no
    x264, no x265, no fdk-aac, and ffmpeg's own AAC encoder is disabled by name
    (`--disable-encoder=aac`). `Tools/build-ffmpeg.sh --check` verifies this on the binaries
    that go into the bundle, and that the encoder list is exactly the one above.
  - **Decoding:** the build **contains ffmpeg's own software decoders** for H.264 (`h264`),
    HEVC (`hevc`), AAC (`aac`, `aac_latm`), MP3 (`mp3`, `mp3float`) and MPEG-4 part 2
    (`mpeg4`). They are part of ffmpeg's LGPL code and are what reads the user's own files:
    uploads, the inputs of lip sync, imported sound. They ship in the standalone build by
    the owner's decision of 2026-11-15.
  - **MP3 is never encoded.** There is no MP3 encoder in the build, and the server never asks
    ffmpeg for one (the `.mp3` files it stores are what the voice provider returned).
  - ProRes is encoded by ffmpeg's own `prores_ks`, PCM, PNG and MJPEG by ffmpeg's own encoders.

  `ffmpeg -buildconf`:

  ```text
  configuration:
      --arch=arm64
      --target-os=darwin
      --cc=clang
      --enable-cross-compile
      --extra-cflags='-arch arm64 -mmacosx-version-min=27.0'
      --extra-ldflags='-arch arm64 -mmacosx-version-min=27.0'
      --extra-version=flimmer-lgpl
      --disable-gpl
      --disable-nonfree
      --disable-version3
      --disable-autodetect
      --enable-videotoolbox
      --enable-audiotoolbox
      --enable-zlib
      --enable-static
      --disable-shared
      --disable-doc
      --disable-debug
      --disable-ffplay
      --disable-network
      --disable-encoders
      --disable-decoders
      --disable-hwaccels
      --disable-muxers
      --disable-demuxers
      --disable-filters
      --disable-protocols
      --disable-devices
      --disable-encoder=aac
      --enable-encoder='h264_videotoolbox,hevc_videotoolbox,aac_at,prores_ks,pcm_s16le,pcm_s24le,pcm_f32le,png,mjpeg,rawvideo,wrapped_avframe'
      --enable-decoder='h264,hevc,vp8,vp9,mpeg4,prores,mjpeg,png,webp,gif,bmp,tiff,rawvideo,wrapped_avframe,aac,aac_latm,mp3,mp3float,flac,vorbis,opus,alac,pcm_*,adpcm_ima_wav,adpcm_ms,adpcm_ima_qt'
      --enable-demuxer='mov,matroska,avi,wav,w64,mp3,flac,aiff,ogg,aac,caf,gif,image2,image2pipe,image_png_pipe,image_jpeg_pipe,image_webp_pipe,image_bmp_pipe,image_tiff_pipe,image_gif_pipe,yuv4mpegpipe'
      --enable-muxer='mov,mp4,wav,image2,image2pipe,null,md5,framemd5,yuv4mpegpipe,rawvideo,pcm_s16le'
      --enable-filter='scale,pad,setsar,fps,tpad,trim,setpts,format,concat,color,null,copy,crop,transpose,hflip,vflip,rotate,atrim,asetpts,afade,adelay,volume,amix,acopy,aresample,apad,anull,aformat,testsrc2,sine,anullsrc'
      --enable-protocol='file,pipe'
      --enable-indev=lavfi
  
  Exiting with exit code 0
  ```

### Node.js

`Contents/Helpers/node` is the `bin/node` of the official macOS arm64 tarball of **Node.js
26.13.1** (`https://nodejs.org/dist/v26.13.1/node-v26.13.1-darwin-arm64.tar.xz`, SHA-256
`af6202f5370a3a5209e85dc543758dfd9f44c8726626a236730cd603a67a8559`, checked by
`Tools/fetch-node.sh`), with its symbol table stripped and signed with Flimmer's identity.
Node.js is MIT licensed. Its LICENSE file, which is in the bundle as
`Contents/Resources/licenses/node/LICENSE` (152 kB), also carries the licences of what is
built into the binary or shipped with Node.js. It names these components, each with its own
licence text: Acorn, c-ares, merve, ittapi, amaro, swc, ICU, libuv, LIEF, llhttp, corepack, undici, postject, OpenSSL, Punycode.js, V8, SipHash, zlib, simdjson, simdutf, ada, minimatch, npm, GYP, inspector_protocol, jinja2, markupsafe, cpplint.py, gypi_to_gn.py, gtest, nghttp2, caja, brotli, zstd, HdrHistogram, node-heapdump, rimraf, uvwasi, ngtcp2, nghttp3, node-fs-extra, on-exit-leak-free, sonic-boom.

Only `bin/node` is bundled: npm, corepack and the headers that the same tarball contains are
not.

### PGlite and PostgreSQL

The helper's database is [PGlite](https://pglite.dev) (`@electric-sql/pglite` 0.5.16): PostgreSQL
compiled to WebAssembly, with its data files and extension archives
(`node_modules/@electric-sql/pglite/dist`). PGlite is dual-licensed under Apache-2.0 and the
PostgreSQL License; its package ships the Apache-2.0 text
(`node_modules/@electric-sql/pglite/LICENSE`). PostgreSQL itself is under the PostgreSQL License:

```text
PostgreSQL Database Management System
(also known as Postgres, formerly known as Postgres95)

Portions Copyright (c) 1996-2025, PostgreSQL Global Development Group

Portions Copyright (c) 1994, The Regents of the University of California

Permission to use, copy, modify, and distribute this software and its
documentation for any purpose, without fee, and without a written agreement
is hereby granted, provided that the above copyright notice and this
paragraph and the following two paragraphs appear in all copies.

IN NO EVENT SHALL THE UNIVERSITY OF CALIFORNIA BE LIABLE TO ANY PARTY FOR
DIRECT, INDIRECT, SPECIAL, INCIDENTAL, OR CONSEQUENTIAL DAMAGES, INCLUDING
LOST PROFITS, ARISING OUT OF THE USE OF THIS SOFTWARE AND ITS
DOCUMENTATION, EVEN IF THE UNIVERSITY OF CALIFORNIA HAS BEEN ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.

THE UNIVERSITY OF CALIFORNIA SPECIFICALLY DISCLAIMS ANY WARRANTIES,
INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
AND FITNESS FOR A PARTICULAR PURPOSE.  THE SOFTWARE PROVIDED HEREUNDER IS
ON AN "AS IS" BASIS, AND THE UNIVERSITY OF CALIFORNIA HAS NO OBLIGATIONS TO
PROVIDE MAINTENANCE, SUPPORT, UPDATES, ENHANCEMENTS, OR MODIFICATIONS.
```

### libvips and the libraries built into it (sharp)

`sharp` 0.34.5 (Apache-2.0) does the image work (thumbnails, metadata, format conversion). Its
add-on `sharp-darwin-arm64.node` loads **`libvips-cpp.8.17.3.dylib`** from the package
`@img/sharp-libvips-darwin-arm64` 1.2.4, the prebuilt library the sharp project publishes. It is
a **dynamic library, loaded at run time**, in a file of its own in the bundle, and it can be
replaced by another build of the same library (and the bundle signed again); that is how the
LGPL's condition is met. The package states **LGPL-3.0-or-later** for the binary as a whole,
because of what is built into it. The build scripts and the exact sources are the sharp
project's: [github.com/lovell/sharp-libvips](https://github.com/lovell/sharp-libvips), release
v1.2.4. The texts are [Licenses/LGPL-3.0.txt](Licenses/LGPL-3.0.txt) and
[Licenses/GPL-3.0.txt](Licenses/GPL-3.0.txt) (the LGPL 3.0 is written as additions to the GPL
3.0; nothing here is under the GPL itself), both in the bundle under
`Contents/Resources/licenses/`.

Built into the library, with the versions in the package's `versions.json` and the licences
the sharp-libvips project lists for them:

| Library | Version | Licence |
|---|---|---|
| libvips | 8.17.3 | LGPL 2.1 or later |
| aom (AV1) | 3.13.1 | BSD 2-clause |
| libarchive | 3.8.2 | BSD 2-clause |
| cairo | 1.18.4 | LGPL 2.1 or MPL 1.1 |
| cgif | 0.5.0 | MIT |
| libexif | 0.6.25 | LGPL 2.1 or later |
| expat | 2.7.3 | MIT |
| libffi | 3.5.2 | MIT |
| fontconfig | 2.17.1 | MIT-style (fontconfig licence) |
| freetype | 2.14.1 | FreeType License (the alternative to the GPL 2 it is also offered under) |
| fribidi | 1.0.16 | LGPL 2.1 or later |
| glib | 2.86.1 | LGPL 2.1 or later |
| harfbuzz | 12.1.0 | MIT ("Old MIT") |
| libheif | 1.20.2 | LGPL 3.0 or later |
| highway | 1.3.0 | Apache-2.0 or BSD 3-clause |
| libimagequant | 2.4.1 | BSD 2-clause (the 2.x line sharp uses) |
| lcms2 | 2.17 | MIT |
| mozjpeg | 0826579 | IJG, BSD 3-clause and zlib (libjpeg-turbo's licences) |
| pango | 1.57.0 | LGPL 2.0 or later |
| pixman | 0.46.4 | MIT |
| libpng | 1.6.50 | libpng licence |
| proxy-libintl | 0.5 | LGPL 2.0 or later |
| librsvg | 2.61.2 | LGPL 2.1 or later |
| libspng | 0.7.4 | BSD 2-clause |
| libtiff | 4.7.1 | libtiff licence (BSD-style) |
| libwebp | 1.6.0 | BSD 3-clause |
| libxml2 | 2.15.1 | MIT |
| zlib-ng | 2.2.5 | zlib |

**Dynamic or static** (checked 2026-11-15 with `otool -L` and `nm` on the files in the
payload). `sharp-darwin-arm64.node` (Apache-2.0) links to `@rpath/libvips-cpp.8.17.3.dylib`
and to the system's libc++ and libSystem, nothing else, and defines no symbol of libvips,
GLib, cairo, pango or any other library in the table: **libvips is a separate dynamic
library**, and nothing LGPL is built into sharp's own add-on. Inside that one dylib the
libraries of the table are statically linked to each other (it exports their symbols; it
links only to system libraries): the LGPL ones among them (libvips, GLib, pango, FriBidi,
librsvg, libexif, libheif, proxy-libintl, and cairo if taken under the LGPL) are built into
a library that is itself distributed under the LGPL 3.0 or later, together with their
permissively licensed neighbours. They cannot be swapped one by one, but the dylib as a whole
can, and the sharp-libvips project publishes the scripts that build it.

**Source, and the offer of it.** The build scripts, the list of exact source versions
(`versions.json` in the package, the table above) and the patches are the sharp-libvips
project's, at [github.com/lovell/sharp-libvips](https://github.com/lovell/sharp-libvips),
tag `v1.2.4`; each library's source is the upstream release of the version in the table.
Brattoo AB publishes that source (the tagged scripts, the source tarballs of the LGPL
libraries they name, and the three patches the scripts apply to them) beside each download of
Flimmer that contains this library, and for three years from each such release sends it to
anyone who asks, the same way as for ffmpeg above. For 0.9.0 and 0.9.1 the files are under
`https://flimmer.brattoo.com/releases/lgpl-sources/` and are named under "Source code of the
LGPL parts: the published files" below. Read from `build/posix.sh` at the tag (2026-12-02):
the script fetches exactly the versions in the table, applies
`glib-without-gregex.patch` to GLib, and applies `libvips-cpp-soversion.patch` and
`vips-8-heifsave-disable-hbr-support.patch` to libvips, besides its own `sed` edits.

Not verified here: the licence column is the sharp-libvips project's own statement, not read
from each library's source. The package's `README.md` carries the project's own table (the
payload leaves README files out, so it is not in the bundle); it names the LGPL libraries as
used under "LGPLv3" (each is "or later") and cairo as used under the Mozilla Public License
2.0. The package has no separate licence file; the texts in `Contents/Resources/licenses/`
cover the LGPL parts.

Formats, said plainly: the library can encode and decode **AV1 stills (AVIF)** with aom, a
software codec; AV1 is published as royalty-free by the Alliance for Open Media. libheif is
built **without** an HEVC codec (no x265, libde265 or kvazaar is in the binary), so it neither
encodes nor decodes HEIC.

### cairo, pango and the other libraries of canvas

`canvas` 3.2.1 (node-canvas, MIT) draws colour palettes and text for the server. Its prebuilt
add-on `canvas.node` (published 2026-01-10 as `canvas-v3.2.1-napi-v7-darwin-arm64.tar.gz` on
the project's GitHub release) loads 30 **dynamic libraries** that the node-canvas project
ships beside it, `node_modules/canvas/build/Release/*.dylib`. They are Homebrew's builds of
the day the add-on was built: node-canvas's prebuild job installs cairo, pango, librsvg and
giflib with Homebrew and copies every library the add-on needs next to it (the scripts are
`prebuild/macOS/preinstall.sh` and `bundle.sh` in the project's 2.x tags; the 3.x job runs
from a branch that could not be read, so this is established from the files themselves:
Homebrew's Cellar paths and build folders are in them).

**Dynamic or static** (checked 2026-11-15 on the files in the payload: `otool -L` of the
add-on and of each library, `nm` for symbols of one library inside another). `canvas.node`
links to 15 of the libraries by `@loader_path` and to the system's libc++ and libSystem; it
defines no symbol of cairo, pango, GLib, librsvg, gdk-pixbuf or FriBidi. Each library links
to the others it needs by `@loader_path`, and to macOS's own libraries for the rest (zlib,
bzip2, Expat, libxml2, libffi, libiconv and the system frameworks, which are part of macOS
and are not shipped). No library that is not LGPL defines symbols of an LGPL one. So **every
LGPL library here is a file of its own, loaded at run time, and no LGPL code is built into
the MIT-licensed add-on or into any other binary**; each can be replaced by another build of
the same library (and the bundle signed again), which is how the LGPL's condition is met.
One thing is built in: `librsvg-2.2.dylib` is written in Rust and contains the Rust crates it
uses. The same holds for the librsvg built into libvips (2.61.2).

**librsvg's Rust crates.** librsvg's source release does not carry the crates themselves: its
`Cargo.lock` names every crate with its exact version and SHA-256, and the crates come from
[crates.io](https://crates.io). So Brattoo AB publishes them too, beside the download, under
`https://flimmer.brattoo.com/releases/lgpl-sources/librsvg-crates/`: 480 `.crate` files, every
crate that the `Cargo.lock` of librsvg 2.61.3 (this library) or of librsvg 2.61.2 (the one in
libvips) takes from crates.io, each file as crates.io serves it, and `SHA256SUMS` beside them
with the checksums the two `Cargo.lock` files pin (`shasum -a 256 -c SHA256SUMS`). The set is
larger than what is linked into the macOS binaries, since a `Cargo.lock` also names the crates
for other platforms (Windows, WebAssembly, Android and others) and those librsvg uses only for
its tests and benchmarks; all of them are published, as `cargo vendor` would gather them. They
are sent on request for three years the same way as the rest of the LGPL sources.

Their licences, read from each crate's own `Cargo.toml` (2026-12-02): six crates are under the
**Mozilla Public License 2.0** alone: `cssparser` 0.35.0, `cssparser-color` 0.3.0,
`cssparser-macros` 0.6.1, `selectors` 0.31.0, `dtoa-short` 0.3.5 and `mp4parse` 0.17.0. The
MPL 2.0 lets them ship inside a binary under other terms as long as their source is available
to those who receive the binary and they are told how to get it; the published crates and this
paragraph do that, and Flimmer changes none of them. The licence's full text is in
[Licenses/MPL-2.0.txt](Licenses/MPL-2.0.txt) (in the app: Help › Licenses; in the bundle:
`Contents/Resources/licenses/MPL-2.0.txt`), copied unchanged from
the `LICENSE` file of the `cssparser` 0.35.0 crate (the same file is in `cssparser-macros` and
`mp4parse`; `dtoa-short`'s copy differs only by one space at the end of a line), and it is at
[mozilla.org/MPL/2.0](https://mozilla.org/MPL/2.0/). Every other crate is under MIT,
Apache-2.0 (some with the LLVM exception), BSD 2-clause or 3-clause, ISC, Zlib, Unicode-3.0,
BSL-1.0, 0BSD or the Unlicense, or offers a choice among them; `r-efi` 5.3.0, a crate for UEFI
firmware that no Mac build uses, offers the LGPL 2.1 or later beside MIT and Apache-2.0. **No
crate is under the GPL.** Not established: that the canvas and sharp-libvips prebuilds were
built with the two `Cargo.lock` files unchanged; their build recipes have not been read.

| Files | Library and version | How the version was established | Licence | Text |
|---|---|---|---|---|
| `libcairo.2`, `libcairo-gobject.2` | cairo **1.18.4** | asked the library (`cairo_version_string`); certain | LGPL 2.1 or MPL 1.1 (used under the LGPL 2.1) | [cairo-COPYING](Licenses/native/cairo-COPYING.txt), [LGPL-2.1](Licenses/LGPL-2.1.txt), [MPL-1.1](Licenses/MPL-1.1.txt) |
| `libpango-1.0.0`, `libpangocairo-1.0.0`, `libpangoft2-1.0.0` | pango **1.57.0** (Homebrew revision 1) | asked the library (`pango_version_string`); the Cellar path `pango/1.57.0_1` is in the file; certain | LGPL 2.0 or later | [LGPL-2.0](Licenses/LGPL-2.0.txt) |
| `libglib-2.0.0`, `libgobject-2.0.0`, `libgio-2.0.0`, `libgmodule-2.0.0` | GLib **2.86.3** | asked the library (`glib_major_version` …); Cellar path `glib/2.86.3`; library version 8601.3.0; certain | LGPL 2.1 or later | [LGPL-2.1](Licenses/LGPL-2.1.txt) |
| `librsvg-2.2` | librsvg **2.61.3** (Homebrew revision 1) | asked the library (`rsvg_major_version` …); its build folder `librsvg-2.61.3` is in the file; certain | LGPL 2.1 or later | [LGPL-2.1](Licenses/LGPL-2.1.txt) |
| `libgdk_pixbuf-2.0.0` | gdk-pixbuf **2.44.4** | asked the library (`gdk_pixbuf_version`); Cellar path; certain | LGPL 2.1 or later | [LGPL-2.1](Licenses/LGPL-2.1.txt) |
| `libfribidi.0` | GNU FriBidi **1.0.16** | asked the library (`fribidi_version_info`); certain | LGPL 2.1 or later | [LGPL-2.1](Licenses/LGPL-2.1.txt) |
| `libintl.8` | libintl, the runtime library of GNU gettext **0.26** (Homebrew revision 1) | the Cellar path `gettext/0.26_1` is in the file; library version 13.5.0; certain | LGPL 2.1 or later (the rest of gettext is GPL and is not shipped) | [LGPL-2.1](Licenses/LGPL-2.1.txt) |
| `libgraphite2.3.2.1` | Graphite2 **1.3.14** | asked the library (`gr_engine_version`); certain | LGPL 2.1 or later (also offered under MPL 1.1 and GPL 2; used under the LGPL) | [graphite2-COPYING](Licenses/native/graphite2-COPYING.txt), [LGPL-2.1](Licenses/LGPL-2.1.txt) |
| `libharfbuzz.0` | HarfBuzz **12.3.0** | asked the library (`hb_version_string`); library version 61230; certain | MIT ("Old MIT") | [harfbuzz-COPYING](Licenses/native/harfbuzz-COPYING.txt) |
| `libfreetype.6` | FreeType **2.14.1** (Homebrew revision 1) | asked the library (`FT_Library_Version`); certain | FreeType License (the alternative to the GPL 2 it is also offered under) | [freetype-FTL](Licenses/native/freetype-FTL.txt), [freetype-LICENSE](Licenses/native/freetype-LICENSE.txt) |
| `libfontconfig.1` | Fontconfig **2.17.1** | asked the library (`FcGetVersion`: 21701); Cellar path; certain | MIT-style (fontconfig's own) | [fontconfig-COPYING](Licenses/native/fontconfig-COPYING.txt) |
| `libpixman-1.0` | pixman **0.46.4** | asked the library (`pixman_version_string`); certain | MIT | [pixman-COPYING](Licenses/native/pixman-COPYING.txt) |
| `libpng16.16` | libpng **1.6.53** | asked the library (`png_get_libpng_ver`); certain | libpng licence (PNG Reference Library License 2) | [libpng-LICENSE](Licenses/native/libpng-LICENSE.txt) |
| `libjpeg.8.3.2` | libjpeg-turbo **3.1.3** (build 20251210) | the version string in the file; certain | IJG, BSD 3-clause and zlib | [libjpeg-turbo-LICENSE](Licenses/native/libjpeg-turbo-LICENSE.md.txt), [README.ijg](Licenses/native/libjpeg-turbo-README.ijg.txt) |
| `libgif.7.2.0` | giflib **5.2.2** | the file states no version (no version function or string; its library version 7.2.0 is the same in giflib 5.2.x and 6.1.x). It is the library of Homebrew's bottle `giflib 5.2.2` (bottle identity, below), whose formula builds `giflib-5.2.2.tar.gz`; certain | MIT | [giflib-COPYING](Licenses/native/giflib-COPYING.txt) |
| `libpcre2-8.0` | PCRE2 **10.47** (2025-10-21) | asked the library (`pcre2_config`); certain | BSD 3-clause with the PCRE2 exception | [pcre2-LICENCE](Licenses/native/pcre2-LICENCE.txt) |
| `libX11.6` | libX11 **1.8.12** | the Cellar path `libx11/1.8.12` is in the file; certain | MIT (X11) | [libX11-COPYING](Licenses/native/libX11-COPYING.txt) |
| `libXext.6` | libXext **1.3.6** | the file states no version (no version function or string; library version 11.0.0). It is the library of Homebrew's bottle `libxext 1.3.6` (bottle identity, below), whose formula builds `libXext-1.3.6.tar.gz`; certain | MIT (X11) | [libXext-COPYING](Licenses/native/libXext-COPYING.txt) |
| `libXrender.1` | libXrender **0.9.12** | the file states no version (the only version in it is the RENDER protocol's, asked of an X server; library version 5.0.0). It is the library of Homebrew's bottle `libxrender 0.9.12` (bottle identity); certain | MIT (X11) | [libXrender-COPYING](Licenses/native/libXrender-COPYING.txt) |
| `libXau.6` | libXau **1.0.12** | the file states no version (library version 7.0.0). It is the library of Homebrew's bottle `libxau 1.0.12` (bottle identity); certain | MIT (X11) | [libXau-COPYING](Licenses/native/libXau-COPYING.txt) |
| `libXdmcp.6` | libXdmcp **1.1.5** | the file states no version (library version 7.0.0). It is the library of Homebrew's bottle `libxdmcp 1.1.5` (bottle identity); certain | MIT (X11) | [libXdmcp-COPYING](Licenses/native/libXdmcp-COPYING.txt) |
| `libxcb.1.1.0`, `libxcb-render.0.0.0`, `libxcb-shm.0.0.0` | libxcb **1.17.0** | the files state no version (library versions 3.0.0, 1.0.0, 1.0.0; no string). They are the libraries of Homebrew's bottle `libxcb 1.17.0`, its first rebuild (bottle identity); certain | MIT (X11) | [libxcb-COPYING](Licenses/native/libxcb-COPYING.txt) |

"Asked the library" means the library was loaded and its own version function or variable
was read (2026-11-15). "The file states no version" means just that: nothing in the file
says which release it is, so the version is established by the bottle identity instead.

**Bottle identity** (2026-11-15). Every one of the 30 libraries is, unchanged, the library
of the same name in one of Homebrew's bottles for Apple silicon and macOS 15 ("arm64
Sequoia"; the files' own `LC_BUILD_VERSION` says macOS 15). Each bottle was fetched from
Homebrew's registry (`ghcr.io/homebrew/core/<formula>`), its SHA-256 checked against the
registry's manifest, and its library compared with the file in the payload: the `LC_UUID`
that the linker stamps on a library from its contents is the same, and the code and constant
data (`__TEXT,__text` and `__TEXT,__const`) are byte for byte the same, for 30 of 30 (the
only difference is the install name, which node-canvas's bundling rewrites to
`@loader_path`). A bottle carries the formula it was built from (`.brew/<formula>.rb`), with
the URL and the SHA-256 of the source and the patches applied; that is where the versions
of the libraries without one in the file come from, and what confirms the sources below.

| Homebrew bottle (arm64 Sequoia) | SHA-256 of the bottle | Libraries in the payload |
|---|---|---|
| cairo 1.18.4, rebuild 1 | `c3c657a2dd0fac3e84d3c5d4e8327313f0ef217f26da2f73fbc50765fc9e9502` | `libcairo.2`, `libcairo-gobject.2` |
| pango 1.57.0_1 | `b81624cd5d7a41cfa1242840ca5d8deb0e03e9fa1951841690fa1a94291293ef` | `libpango-1.0.0`, `libpangocairo-1.0.0`, `libpangoft2-1.0.0` |
| glib 2.86.3 | `f9c803947af3f8d5c13008c1553b568cdba941c765e4eee1aefd2007186c34f2` | `libglib-2.0.0`, `libgobject-2.0.0`, `libgio-2.0.0`, `libgmodule-2.0.0` |
| gdk-pixbuf 2.44.4 | `0b34cc23df643d3c751ca5f447f23f7b7b816c11c9c051d9c95eb580e97e29e6` | `libgdk_pixbuf-2.0.0` |
| librsvg 2.61.3_1 | `eb5c09756434b0eb037349ac33e32b48b6b056eca9d412880ad247fc9d4ee1d8` | `librsvg-2.2` |
| fribidi 1.0.16 | `4904bb3375c1b1f2539cb657fbf17b0d93c050904febbba51e9dd690f3540e3b` | `libfribidi.0` |
| gettext 0.26_1 | `f1aa739f3f4b720b7abf4512af6d1c470feafe57b15ebca25c45f8b22afe7ab5` | `libintl.8` |
| graphite2 1.3.14, rebuild 2 | `a805dafe03fc697a0d2157a92d110be687f7136d360a483ca43c8f81cdfe4852` | `libgraphite2.3.2.1` |
| harfbuzz 12.3.0 | `c98555feee8bf760272e01fd48f889ae81fc38f1cdd40c0364477c1fe4d26a58` | `libharfbuzz.0` |
| freetype 2.14.1_1 | `40c5e9659d92bf629661a6580fbbf7f962cb98b81ac982dbfa23d30e4ddaf6d7` | `libfreetype.6` |
| fontconfig 2.17.1 (the first build and rebuild 1 hold the same library) | `b292b9e4ef57b6ed6190119972bffad4d326798f08b9ee74a1776b3eb94fc9a0`, `357516db5db5eb0cf5936333ef5845e600a0e01fbe80909b994f159b9d18bb22` | `libfontconfig.1` |
| pixman 0.46.4 (the first build and rebuild 1 hold the same library) | `47c77f5ccc98501480075a102c991846fe45743d10aa6ae9618b0e1c0c774021`, `86f5fc013d2b22bbe41c1c14661287bf8e8e4c3ac95cd05b08b886d24918fe34` | `libpixman-1.0` |
| libpng 1.6.53 | `9be8313689149a8cc6623088b1140dac0ff9cf529f5dfde84f2d160a1b0ef588` | `libpng16.16` |
| jpeg-turbo 3.1.3 | `b33d21a69c9d9617f0ea4197a9a5f428078f7f0f6e6388151ca1d15210542c07` | `libjpeg.8.3.2` |
| giflib 5.2.2 | `bf188a3d3e386e0b100831ca92173118c74645b033b56b4a7c148a91c2cfecb5` | `libgif.7.2.0` |
| pcre2 10.47 | `603fb4c2e2d04c59cb75525a47758abbab20027f3f2296cc170fba64f9fb4b9a` | `libpcre2-8.0` |
| libx11 1.8.12 | `57ccd55767fd6ffc7d32940d1c59d59b42c82abff4abf795b4ca0df489da42f1` | `libX11.6` |
| libxext 1.3.6 | `a0434e871b6dfa64f18757e5d6df179308bcf1b53e5fa233c7d54222be8d513b` | `libXext.6` |
| libxrender 0.9.12 | `edcb8884f9d33219d276051be3b5ad64f390cdf3abe9794d9a0050c02895c3a7` | `libXrender.1` |
| libxau 1.0.12 | `e8a5fedbd9e5c49f10006171decc5b1e56c48fbd4267e7668f813e47c0da984f` | `libXau.6` |
| libxdmcp 1.1.5 | `b09a915dae5b45371a86f20a4ccce13c16c7a8eadc843b665e91bc5b2d2143ce` | `libXdmcp.6` |
| libxcb 1.17.0, rebuild 1 | `cce8d9e12c3f0b2fdbffbb3f7ba02f7e25cf3fa495b3e759d34a6264599543b3` | `libxcb.1.1.0`, `libxcb-render.0.0.0`, `libxcb-shm.0.0.0` |

**Source of the LGPL libraries, and the offer of it.** The node-canvas project does not say
which sources its libraries were built from; they are Homebrew's builds, so the source is
the upstream release that Homebrew's formula names, with the patches the formula applies.
The formula is the one each bottle carries (bottle identity, above), which is also the build
recipe; the URLs, checksums and patches below were read from those files and agree with
`Formula/` in [github.com/Homebrew/homebrew-core](https://github.com/Homebrew/homebrew-core)
as it was on 2026-01-10:

| Library | Source |
|---|---|
| cairo 1.18.4 | `https://cairographics.org/releases/cairo-1.18.4.tar.xz` (SHA-256 `445ed8208a6e4823de1226a74ca319d3600e83f6369f99b14265006599c32ccb`) |
| pango 1.57.0 | `https://download.gnome.org/sources/pango/1.57/pango-1.57.0.tar.xz` (`890640c841dae77d3ae3d8fe8953784b930fa241b17423e6120c7bfdf8b891e7`), with pango's own commit `4403954455f2b4a815b32e11c44f79b2e665e94c` applied by Homebrew (formula revision 1) |
| GLib 2.86.3 | `https://download.gnome.org/sources/glib/2.86/glib-2.86.3.tar.xz` (`b3211d8d34b9df5dca05787ef0ad5d7ca75dec998b970e1aab0001d229977c65`), with Homebrew's `Patches/glib/hardcoded-paths.diff` (homebrew-core `1cf441a0`) |
| gdk-pixbuf 2.44.4 | `https://download.gnome.org/sources/gdk-pixbuf/2.44/gdk-pixbuf-2.44.4.tar.xz` (`93a1aac3f1427ae73457397582a2c38d049638a801788ccbd5f48ca607bdbd17`) |
| librsvg 2.61.3 | `https://download.gnome.org/sources/librsvg/2.61/librsvg-2.61.3.tar.xz` (`a56d2c80d744ad2f2718f85df466fe71d24ff1f9bc3e5ef588bde4d7e87815f2`); formula revision 1 changes no source |
| FriBidi 1.0.16 | `https://github.com/fribidi/fribidi/releases/download/v1.0.16/fribidi-1.0.16.tar.xz` (`1b1cde5b235d40479e91be2f0e88a309e3214c8ab470ec8a2744d82a5a9ea05c`) |
| gettext 0.26 (libintl) | `https://ftp.gnu.org/gnu/gettext/gettext-0.26.tar.gz` (`39acf4b0371e9b110b60005562aace5b3631fed9b1bb9ecccfc7f56e58bb1d7f`) |
| Graphite2 1.3.14 | `https://github.com/silnrsi/graphite/releases/download/1.3.14/graphite2-1.3.14.tgz` (`f99d1c13aa5fa296898a181dff9b82fb25f6cc0933dbaa7a475d8109bd54209d`) |

Brattoo AB publishes these sources (the tarballs and the two patches) beside each download of
Flimmer that contains the libraries, and for three years from each such release sends them
to anyone who asks, the same way as for ffmpeg above. For 0.9.0 and 0.9.1 the files are under
`https://flimmer.brattoo.com/releases/lgpl-sources/` and are named under "Source code of the
LGPL parts: the published files" below. Flimmer changes nothing in the libraries.

Established since (2026-11-15), and no longer an assumption: the libraries are Homebrew's
bottles, and each bottle's own formula names the source, checksum and patches written above
(bottle identity). The eight tarballs were downloaded on 2026-12-02, and each one's SHA-256
is the one in the table; Homebrew's GLib patch has the SHA-256 that Homebrew's formula pins
for it (`d846efd0bf62918350da94f850db33b0f8727fece9bfaf8164566e3094e80c97`). Not verified
here: the pango patch was taken from pango's own repository (GitLab generates it; Homebrew's
pinned checksum for it was not on hand), and no library was rebuilt from its source to
compare.

**For the owner:** *that Homebrew's bottles came from the named formula revisions.* This is
shown by the bottles themselves (bottle identity) for all 30 libraries, with the limits
stated in "Not verified here"; what is left is for the owner to accept that evidence. The
sources are published as files beside the download (the section below), not only offered
on request.

### Skia (@napi-rs/canvas)

`pdf-parse` (Apache-2.0) reads PDF scripts through `pdfjs-dist` (pdf.js, Apache-2.0), which
needs a canvas in Node and loads `@napi-rs/canvas` 0.1.80 (MIT; published 2025-09-13). Its
add-on `skia.darwin-arm64.node` is one file with **[Skia](https://skia.org) built in**,
statically, with the libraries Skia is built with and the add-on's own Rust code. It links
to system libraries only (`otool -L`: libc++, libiconv, libSystem, ApplicationServices,
CoreFoundation, CoreGraphics, CoreText). **Nothing in it is under the LGPL or the GPL**: no
symbol or string of GLib, cairo, pango or another LGPL library is in the file, and Skia's
build takes none.

Skia's version: **milestone 140** (`SK_MILESTONE 140`), commit
`1fdbea293a53b270e3f5e74c92cc6670d68412ff` of `google/skia`. Established from the
@napi-rs/canvas repository at its tag `v0.1.80`: the `skia` submodule points at that commit,
and Skia's `include/core/SkMilestone.h` there says 140. The file itself states no Skia
version: it is stripped (`nm` shows only the 329 symbols it imports) and no milestone string
is in it, so the version is that of the tag the package was published from. What is built in
was established from the build script at
that tag (`scripts/build-skia.js`: the `skia_use_…` arguments), from Skia's `DEPS` at that
commit (which revision of each library), from strings in the binary, and for JPEG XL from
what the add-on does:

| Built in | Version | How established | Licence | Text |
|---|---|---|---|---|
| Skia | m140, commit `1fdbea29` | the tag's submodule (read again from GitHub 2026-11-15); the file states no version | BSD 3-clause | [skia-LICENSE](Licenses/native/skia-LICENSE.txt) |
| FreeType (with WOFF2 through Brotli) | Chromium's snapshot `1518bc83` | `skia_use_freetype=true`, not the system's; `DEPS`; FreeType's strings are in the binary | FreeType License | [freetype-FTL](Licenses/native/freetype-FTL.txt) |
| HarfBuzz | snapshot `08b52ae2` | `skia_use_harfbuzz=true`; `DEPS`; strings | MIT ("Old MIT") | [harfbuzz-COPYING](Licenses/native/harfbuzz-COPYING.txt) |
| libpng | **1.6.43** | the version string in the binary; certain | libpng licence | [libpng-LICENSE](Licenses/native/libpng-LICENSE.txt) |
| libjpeg-turbo | **3.1.0** | the version string in the binary; certain | IJG, BSD 3-clause and zlib | [libjpeg-turbo-LICENSE](Licenses/native/libjpeg-turbo-LICENSE.md.txt), [README.ijg](Licenses/native/libjpeg-turbo-README.ijg.txt) |
| libwebp | snapshot `845d5476` | `skia_use_libwebp_decode/encode=true`; `DEPS`; VP8 strings | BSD 3-clause, with the WebM project's patent grant | [libwebp-COPYING](Licenses/native/libwebp-COPYING.txt) |
| zlib (Chromium's) | **1.3.0.1** | the version string `1.3.0.1-motley` in the binary; certain | zlib | [zlib-LICENSE](Licenses/native/zlib-LICENSE.txt) |
| Expat | snapshot `8e49998f` | `skia_use_expat=true`, not the system's; Expat's strings | MIT | [expat-COPYING](Licenses/native/expat-COPYING.txt) |
| ICU | **74** | the data name `icudt74l` in the binary; certain | Unicode License v3 (and the third-party notices in ICU's licence file) | [icu-LICENSE](Licenses/native/icu-LICENSE.txt) |
| Wuffs (GIF decoding) | release mirror `e3f919cc` | `skia_use_wuffs=true`; Wuffs strings | Apache-2.0 or MIT | [Apache-2.0](Licenses/Apache-2.0.txt) |
| Brotli | snapshot `6d03dfbe` | **in the binary**: Brotli's built-in dictionary is there (it begins `timedownlifeleftbackcodedata…`); used by `skia_use_freetype_woff2=true` and by libjxl. The file states no Brotli version; the snapshot is Skia's `DEPS` | MIT | [brotli-LICENSE](Licenses/native/brotli-LICENSE.txt) |
| libjxl with Highway (JPEG XL decoding) | snapshots `a205468b`, `42436025` | **in the binary** (settled 2026-11-15, see below). The file states no version of either; the snapshots are Skia's `DEPS` | BSD 3-clause; Highway Apache-2.0 or BSD 3-clause | [libjxl-LICENSE](Licenses/native/libjxl-LICENSE.txt), [highway-LICENSE-BSD3](Licenses/native/highway-LICENSE-BSD3.txt) |
| libavif | **1.0.4** | the file states no version (libavif's messages are in it, its version string is not). `Cargo.toml` at the tag asks for `libavif-sys` 0.17, and the only release of that line on crates.io is `0.17.0+libavif.1.0.4`, which carries libavif 1.0.4's source. Skia's own libavif is off (`skia_use_libavif=false`) | BSD 2-clause, and the licences of the code it includes, in its licence file | [libavif-LICENSE](Licenses/native/libavif-LICENSE.txt) |
| aom (AV1, for AVIF stills) | **3.11.0** | the version string in the binary ("AOMedia Project AV1 Encoder v3.11.0"); certain. It is what the crate `libaom-sys` `0.17.2+libaom.3.11.0` builds | BSD 2-clause, with the Alliance for Open Media Patent License 1.0 | [aom-LICENSE](Licenses/native/aom-LICENSE.txt) |
| mimalloc | not read | its strings are in the binary; `Cargo.toml` (`mimalloc-safe`) | MIT (© Microsoft Corporation, Daan Leijen) | the MIT text below |
| Rust crates: `napi` 3.3.0, `cssparser` 0.35.0, `regex` 1.11.2, `regex-automata` 0.4.10, `regex-syntax` 0.8.6, `tokio` 1.47.1, `nom` 8.0.0, `uuid` 1.18.1, `base64-simd` 0.8.0, `cfb` 0.7.3, `smallvec` 1.15.1, `memchr` 2.7.5, `aho-corasick` 1.1.3 and the Rust standard library (compiler commit `29483883`) | as named | their source paths in the binary: these 13 are every crate the file names. The whole tree cannot be read: the repository has no `Cargo.lock` at the tag (it is in `.gitignore`). `Cargo.toml` there names the direct dependencies: `anyhow`, `base64-simd`, `cssparser`, `cssparser-color`, `infer`, `libavif`, `libavif-sys`, `napi`, `napi-derive`, `nom`, `num_cpus`, `regex`, `rgb`, `serde`, `serde_derive`, `serde_json`, `thiserror`, `uuid`, `mimalloc-safe` | MIT, or MIT or Apache-2.0; **`cssparser` is MPL 2.0** (unmodified, source on crates.io; the same version is among librsvg's published crates, `releases/lgpl-sources/librsvg-crates/cssparser-0.35.0.crate`) | [Apache-2.0](Licenses/Apache-2.0.txt), [MPL-2.0](Licenses/MPL-2.0.txt), the MIT text below |

**libjxl is in the add-on.** The evidence, in the order it was looked for (2026-11-15):

1. *Symbols:* none to read. The file is stripped; `nm -a` lists 329 imported symbols and no
   defined one, mangled or demangled, so no `Jxl…`, `jxl::` or `hwy::` name can be there.
2. *Strings:* Skia's JPEG XL codec is compiled in: the path `../../src/codec/SkJpegxlCodec.cpp`
   and the format name `jpegxl` are in the binary. That file is only built when
   `skia_use_libjxl_decode` is on, and it calls libjxl. libjxl and Highway themselves leave
   no string: a release build of libjxl compiles its messages out, and no `JxlDecoder`,
   `libjxl` or `hwy` text is in the file (the earlier search was right about that).
3. *Build configuration at the tag* (`scripts/build-skia.js`, `v0.1.80`):
   `skia_use_libjxl_decode` is true for every target but riscv64, so for
   `aarch64-apple-darwin`; the source is Skia's own checkout of libjxl and Highway
   (`third_party/externals`, the `DEPS` revisions in the table), not a system library.
4. *What it does:* a 16×16 picture was written as PNG by the add-on, converted to JPEG XL with
   `cjxl` 0.11.1 (a bare codestream, starting `FF 0A`, lossless; and a container file,
   lossy), and both were read back through the add-on's public API (`loadImage`, then
   `getImageData`): both 16×16, and the pixels compared in the lossless file are exactly the
   PNG's. The
   decoding cannot have been the system's: the add-on imports nothing from ImageIO,
   CoreGraphics or CoreText and has no `dlopen` (all 329 imports are from libSystem, libc++
   and Node). It cannot *write* JPEG XL: `toBuffer('image/jxl')` and `encode('jxl')` are
   refused as formats it does not know.
5. *Size:* not used. The file is stripped and linked as one unit, so libjxl's share of its
   24 MB cannot be told apart.

Highway is libjxl's own dependency (libjxl does not build without it), so it is in with it;
nothing in the file names it.

Not in it: dav1d (no string or symbol; AV1 is decoded by aom), libheif (the build script
turns Skia's HEIF support on, which uses a system library that the binary does not link
to), any GPU backend.

Not verified here: the add-on's full list of Rust crates and their exact licences (the file
names 13 crates and the repository has no lock file; the crates of the full tree were not
resolved); libavif's version beyond what the crate's own version says (the file states
none); and Skia's own `third_party` notices beyond the libraries above. The licence texts are
each project's own file, from a nearby release
([Licenses/native/SOURCES.txt](Licenses/native/SOURCES.txt) says which).

### bcrypt (the remaining add-on)

`bcrypt` 5.1.1 (MIT) hashes passwords. Its add-on `bcrypt_lib.node` links to the system's
libc++ and libSystem only and contains, besides the package's own code, OpenBSD's Blowfish
and bcrypt by Niels Provos, under a BSD 4-clause and an ISC-style licence; the notices of
those two files are in
[Licenses/native/bcrypt-NOTICES.txt](Licenses/native/bcrypt-NOTICES.txt). This product
includes software developed by Niels Provos.

**Every native file in the payload** is one of: `canvas.node` and the 30 libraries in its
table, `sharp-darwin-arm64.node`, `libvips-cpp.8.17.3.dylib`, `skia.darwin-arm64.node` and
`bcrypt_lib.node`. `Tools/third-party-notices.mjs --check` finds them by content (Mach-O)
and fails, and the release stops, when one is in the payload whose file name is not written
in this document.

pdf.js also ships, as data: the Liberation fonts (SIL OFL 1.1) and Foxit's standard fonts
(BSD 3-clause) in `pdfjs-dist/standard_fonts`, Adobe's CMap files (BSD 3-clause) in
`pdfjs-dist/cmaps`, colour profiles in `pdfjs-dist/iccs`, and OpenJPEG (BSD 2-clause) and qcms
(MIT) as WebAssembly in `pdfjs-dist/wasm`; each folder has its licence file.

### Source code of the LGPL parts: the published files

For Flimmer 0.9.0 and 0.9.1, **Brattoo AB** publishes these files at
[flimmer.brattoo.com/releases/lgpl-sources/](https://flimmer.brattoo.com/releases/lgpl-sources/),
beside the DMG and the zip under `https://flimmer.brattoo.com/releases/`. `SHA256SUMS` in the
same folder has every file's SHA-256, those in `patches/` and `librsvg-crates/` included
(`shasum -a 256 -c SHA256SUMS`). For three years from
the release Brattoo AB will also send the same files to anyone who asks: open an issue at
[github.com/fltman/flimmer](https://github.com/fltman/flimmer). They were downloaded on
2026-12-02 from the addresses named in the sections above; ffmpeg's tarball is the file the
binaries were built from. The folder `librsvg-crates/` joins them from Flimmer 0.9.1 on (the
same librsvg versions are in 0.9.0, so it completes 0.9.0's sources too); its crates were
downloaded on 2026-12-02 from static.crates.io, and its own `SHA256SUMS` covers them.

| File (under `releases/lgpl-sources/`) | For |
|---|---|
| `ffmpeg-8.1.3.tar.xz`, `ffmpeg-8.1.3.tar.xz.asc` | ffmpeg and ffprobe |
| `cairo-1.18.4.tar.xz`, `cairo-1.18.4.tar.xz.sha256sum` | `canvas` and libvips |
| `pango-1.57.0.tar.xz`, `pango-1.57.0.sha256sum` | `canvas` and libvips |
| `fribidi-1.0.16.tar.xz` | `canvas` and libvips |
| `glib-2.86.3.tar.xz`, `glib-2.86.3.sha256sum` | `canvas` |
| `gdk-pixbuf-2.44.4.tar.xz`, `gdk-pixbuf-2.44.4.sha256sum` | `canvas` |
| `librsvg-2.61.3.tar.xz`, `librsvg-2.61.3.sha256sum` | `canvas` |
| `gettext-0.26.tar.gz`, `gettext-0.26.tar.gz.sig` | `canvas` (libintl) |
| `graphite2-1.3.14.tgz` | `canvas` |
| `patches/pango-4403954455f2b4a815b32e11c44f79b2e665e94c.diff` | `canvas` (Homebrew's pango 1.57.0_1) |
| `patches/homebrew-glib-hardcoded-paths.diff` | `canvas` (Homebrew's GLib) |
| `sharp-libvips-1.2.4.tar.gz` | libvips: the sharp-libvips build scripts at tag `v1.2.4` |
| `vips-8.17.3.tar.xz` | libvips |
| `glib-2.86.1.tar.xz`, `glib-2.86.1.sha256sum` | libvips |
| `librsvg-2.61.2.tar.xz`, `librsvg-2.61.2.sha256sum` | libvips |
| `librsvg-crates/`: 480 `.crate` files and `librsvg-crates/SHA256SUMS` | `canvas` and libvips: the Rust crates of librsvg 2.61.3 and 2.61.2 (see "librsvg's Rust crates" above) |
| `libexif-0.6.25.tar.xz` | libvips |
| `libheif-1.20.2.tar.gz` | libvips |
| `proxy-libintl-0.5.tar.gz` | libvips |
| `patches/sharp-libvips-glib-without-gregex.patch` | libvips (applied to GLib 2.86.1) |
| `patches/sharp-libvips-libvips-cpp-soversion.patch` | libvips |
| `patches/sharp-libvips-vips-8-heifsave-disable-hbr-support.patch` | libvips |
| `SHA256SUMS`, `FETCHED-AT.txt`, `SOURCES.txt` | the checksums of every file, when the files outside `librsvg-crates/` were downloaded, and a table of those files: library, version, licence, SHA-256, source address and how each was verified |

### Flagged npm licences

The generated list below flags every package whose licence is not MIT, ISC, BSD, Apache-2.0,
LGPL or MPL, so that a person reads it. They have been read:

- `argparse` 2.0.1: **Python-2.0** (the Python Software Foundation License; it is a port of
  Python's argparse). Permissive: copies must keep the licence text and the copyright notice,
  which are in the package's `LICENSE`.
- `pako` 1.0.11 and 2.1.0: **MIT AND Zlib** (a JavaScript port of zlib: the port is MIT, the
  zlib parts keep the zlib licence). Both permissive; the texts are in the package's `LICENSE`.

Packages offered under a choice of licences are used under the permissive one: `jszip` (MIT
or GPL 3.0: **MIT**), `dompurify` (MPL 2.0 or Apache-2.0: either may ship), and the others the
list shows with "OR".

### npm packages in the payload

Generated by `Tools/third-party-notices.mjs` from the `package.json` files in the payload that
`Tools/release.sh` bundles; the release stops if this list and the payload differ. Each
package's own licence file is in the bundle, at the path in the last column under
`Contents/Resources/server/`.

<!-- BEGIN GENERATED: npm packages (Tools/third-party-notices.mjs) -->

321 packages. By licence: MIT (255), ISC (33), Apache-2.0 (9), BSD-2-Clause (7), BSD-3-Clause (5), (MIT AND Zlib) (2), (BSD-2-Clause OR MIT OR Apache-2.0) (1), (MIT OR GPL-3.0-or-later) (1), (MIT OR WTFPL) (1), (MPL-2.0 OR Apache-2.0) (1), 0BSD (1), BSD (1), LGPL-3.0-or-later (1), MIT OR SEE LICENSE IN FEEL-FREE.md (1), MIT-0 (1), Python-2.0 (1).

No package is under the GPL or AGPL, and none is without a stated licence.

Flagged, because the licence is not MIT, ISC, BSD, Apache-2.0, LGPL or MPL (each is read and described under "Flagged npm licences" above): `argparse@2.0.1` (Python-2.0), `pako@1.0.11` ((MIT AND Zlib)), `pako@2.1.0` ((MIT AND Zlib)).

Without a licence file of their own in the package (the licence is the one their `package.json` states; the standard texts follow this list): `@hocuspocus/common`, `@hocuspocus/extension-database`, `@hocuspocus/server`, `@hocuspocus/transformer`, `@img/sharp-libvips-darwin-arm64`, `@napi-rs/canvas-darwin-arm64`, `agent-base`, `canvas`, `cookie-signature`, `dingbat-to-unicode`, `drizzle-orm`, `https-proxy-agent`, `isarray`, `pg-types`, `pgpass`, `tr46`.

| Package | Version | Licence | Licence file in `Contents/Resources/server/` |
|---|---|---|---|
| @babel/runtime | 7.28.6 | MIT | `node_modules/@babel/runtime/LICENSE` |
| @electric-sql/pglite | 0.5.16 | Apache-2.0 | `node_modules/@electric-sql/pglite/LICENSE` |
| @hocuspocus/common | 3.4.4 | MIT | none |
| @hocuspocus/extension-database | 3.4.4 | MIT | none |
| @hocuspocus/server | 3.4.4 | MIT | none |
| @hocuspocus/transformer | 3.4.4 | MIT | none |
| @img/colour | 1.1.0 | MIT | `node_modules/@img/colour/LICENSE.md` |
| @img/sharp-darwin-arm64 | 0.34.5 | Apache-2.0 | `node_modules/@img/sharp-darwin-arm64/LICENSE` |
| @img/sharp-libvips-darwin-arm64 | 1.2.4 | LGPL-3.0-or-later | none |
| @mapbox/node-pre-gyp | 1.0.11 | BSD-3-Clause | `node_modules/@mapbox/node-pre-gyp/LICENSE` |
| @napi-rs/canvas | 0.1.80 | MIT | `node_modules/@napi-rs/canvas/LICENSE` |
| @napi-rs/canvas-darwin-arm64 | 0.1.80 | MIT | none |
| @remirror/core-constants | 3.0.0 | MIT | `node_modules/@remirror/core-constants/LICENSE` |
| @tiptap/core | 3.20.4 | MIT | `node_modules/@tiptap/core/LICENSE.md` |
| @tiptap/extension-blockquote | 3.20.4 | MIT | `node_modules/@tiptap/extension-blockquote/LICENSE.md` |
| @tiptap/extension-bold | 3.20.4 | MIT | `node_modules/@tiptap/extension-bold/LICENSE.md` |
| @tiptap/extension-bullet-list | 3.20.4 | MIT | `node_modules/@tiptap/extension-bullet-list/LICENSE.md` |
| @tiptap/extension-code | 3.20.4 | MIT | `node_modules/@tiptap/extension-code/LICENSE.md` |
| @tiptap/extension-code-block | 3.20.4 | MIT | `node_modules/@tiptap/extension-code-block/LICENSE.md` |
| @tiptap/extension-document | 3.20.4 | MIT | `node_modules/@tiptap/extension-document/LICENSE.md` |
| @tiptap/extension-dropcursor | 3.20.4 | MIT | `node_modules/@tiptap/extension-dropcursor/LICENSE.md` |
| @tiptap/extension-gapcursor | 3.20.4 | MIT | `node_modules/@tiptap/extension-gapcursor/LICENSE.md` |
| @tiptap/extension-hard-break | 3.20.4 | MIT | `node_modules/@tiptap/extension-hard-break/LICENSE.md` |
| @tiptap/extension-heading | 3.20.4 | MIT | `node_modules/@tiptap/extension-heading/LICENSE.md` |
| @tiptap/extension-horizontal-rule | 3.20.4 | MIT | `node_modules/@tiptap/extension-horizontal-rule/LICENSE.md` |
| @tiptap/extension-italic | 3.20.4 | MIT | `node_modules/@tiptap/extension-italic/LICENSE.md` |
| @tiptap/extension-link | 3.20.4 | MIT | `node_modules/@tiptap/extension-link/LICENSE.md` |
| @tiptap/extension-list | 3.20.4 | MIT | `node_modules/@tiptap/extension-list/LICENSE.md` |
| @tiptap/extension-list-item | 3.20.4 | MIT | `node_modules/@tiptap/extension-list-item/LICENSE.md` |
| @tiptap/extension-list-keymap | 3.20.4 | MIT | `node_modules/@tiptap/extension-list-keymap/LICENSE.md` |
| @tiptap/extension-ordered-list | 3.20.4 | MIT | `node_modules/@tiptap/extension-ordered-list/LICENSE.md` |
| @tiptap/extension-paragraph | 3.20.4 | MIT | `node_modules/@tiptap/extension-paragraph/LICENSE.md` |
| @tiptap/extension-strike | 3.20.4 | MIT | `node_modules/@tiptap/extension-strike/LICENSE.md` |
| @tiptap/extension-text | 3.20.4 | MIT | `node_modules/@tiptap/extension-text/LICENSE.md` |
| @tiptap/extension-underline | 3.20.4 | MIT | `node_modules/@tiptap/extension-underline/LICENSE.md` |
| @tiptap/extensions | 3.20.4 | MIT | `node_modules/@tiptap/extensions/LICENSE.md` |
| @tiptap/pm | 3.20.4 | MIT | `node_modules/@tiptap/pm/LICENSE.md` |
| @tiptap/starter-kit | 3.20.4 | MIT | `node_modules/@tiptap/starter-kit/LICENSE.md` |
| @types/linkify-it | 5.0.0 | MIT | `node_modules/@types/linkify-it/LICENSE` |
| @types/markdown-it | 14.1.2 | MIT | `node_modules/@types/markdown-it/LICENSE` |
| @types/mdurl | 2.0.0 | MIT | `node_modules/@types/mdurl/LICENSE` |
| @types/node | 25.5.0 | MIT | `node_modules/@types/node/LICENSE` |
| @types/pako | 2.0.4 | MIT | `node_modules/@types/pako/LICENSE` |
| @types/pg | 8.18.0 | MIT | `node_modules/@types/pg/LICENSE` |
| @types/raf | 3.4.3 | MIT | `node_modules/@types/raf/LICENSE` |
| @types/trusted-types | 2.0.7 | MIT | `node_modules/@types/trusted-types/LICENSE` |
| @xmldom/xmldom | 0.8.12 | MIT | `node_modules/@xmldom/xmldom/LICENSE` |
| abbrev | 1.1.1 | ISC | `node_modules/abbrev/LICENSE` |
| accepts | 1.3.8 | MIT | `node_modules/accepts/LICENSE` |
| agent-base | 6.0.2 | MIT | none |
| ansi-regex | 5.0.1 | MIT | `node_modules/ansi-regex/license` |
| append-field | 1.0.0 | MIT | `node_modules/append-field/LICENSE` |
| aproba | 2.1.0 | ISC | `node_modules/aproba/LICENSE` |
| are-we-there-yet | 2.0.0 | ISC | `node_modules/are-we-there-yet/LICENSE.md` |
| argparse | 1.0.10 | MIT | `node_modules/mammoth/node_modules/argparse/LICENSE` |
| argparse | 2.0.1 | Python-2.0 (flagged) | `node_modules/argparse/LICENSE` |
| array-flatten | 1.1.1 | MIT | `node_modules/array-flatten/LICENSE` |
| async-lock | 1.4.1 | MIT | `node_modules/async-lock/LICENSE` |
| async-mutex | 0.5.0 | MIT | `node_modules/async-mutex/LICENSE` |
| balanced-match | 1.0.2 | MIT | `node_modules/balanced-match/LICENSE.md` |
| base64-arraybuffer | 1.0.2 | MIT | `node_modules/base64-arraybuffer/LICENSE` |
| base64-js | 1.5.1 | MIT | `node_modules/base64-js/LICENSE` |
| bcrypt | 5.1.1 | MIT | `node_modules/bcrypt/LICENSE` |
| bl | 4.1.0 | MIT | `node_modules/bl/LICENSE.md` |
| bluebird | 3.4.7 | MIT | `node_modules/bluebird/LICENSE` |
| body-parser | 1.20.4 | MIT | `node_modules/body-parser/LICENSE` |
| brace-expansion | 1.1.12 | MIT | `node_modules/brace-expansion/LICENSE` |
| buffer | 5.7.1 | MIT | `node_modules/buffer/LICENSE` |
| buffer-equal-constant-time | 1.0.1 | BSD-3-Clause | `node_modules/buffer-equal-constant-time/LICENSE.txt` |
| buffer-from | 1.1.2 | MIT | `node_modules/buffer-from/LICENSE` |
| busboy | 1.6.0 | MIT | `node_modules/busboy/LICENSE` |
| bytes | 3.1.2 | MIT | `node_modules/bytes/LICENSE` |
| call-bind-apply-helpers | 1.0.2 | MIT | `node_modules/call-bind-apply-helpers/LICENSE` |
| call-bound | 1.0.4 | MIT | `node_modules/call-bound/LICENSE` |
| canvas | 3.2.1 | MIT | none |
| canvg | 3.0.11 | MIT | `node_modules/canvg/LICENSE` |
| chownr | 1.1.4 | ISC | `node_modules/tar-fs/node_modules/chownr/LICENSE` |
| chownr | 2.0.0 | ISC | `node_modules/chownr/LICENSE` |
| color-support | 1.1.3 | ISC | `node_modules/color-support/LICENSE` |
| concat-map | 0.0.1 | MIT | `node_modules/concat-map/LICENSE` |
| concat-stream | 1.6.2 | MIT | `node_modules/concat-stream/LICENSE` |
| console-control-strings | 1.1.0 | ISC | `node_modules/console-control-strings/LICENSE` |
| content-disposition | 0.5.4 | MIT | `node_modules/content-disposition/LICENSE` |
| content-type | 1.0.5 | MIT | `node_modules/content-type/LICENSE` |
| cookie | 0.7.2 | MIT | `node_modules/cookie/LICENSE` |
| cookie-signature | 1.0.7 | MIT | none |
| core-js | 3.48.0 | MIT | `node_modules/core-js/LICENSE` |
| core-util-is | 1.0.3 | MIT | `node_modules/core-util-is/LICENSE` |
| cors | 2.8.6 | MIT | `node_modules/cors/LICENSE` |
| crelt | 1.0.6 | MIT | `node_modules/crelt/LICENSE` |
| css-line-break | 2.1.0 | MIT | `node_modules/css-line-break/LICENSE` |
| debug | 2.6.9 | MIT | `node_modules/send/node_modules/debug/LICENSE` |
| debug | 4.4.3 | MIT | `node_modules/debug/LICENSE` |
| decompress-response | 6.0.0 | MIT | `node_modules/decompress-response/license` |
| deep-extend | 0.6.0 | MIT | `node_modules/deep-extend/LICENSE` |
| delegates | 1.0.0 | MIT | `node_modules/delegates/License` |
| depd | 2.0.0 | MIT | `node_modules/depd/LICENSE` |
| destroy | 1.2.0 | MIT | `node_modules/destroy/LICENSE` |
| detect-libc | 2.1.2 | Apache-2.0 | `node_modules/detect-libc/LICENSE` |
| dingbat-to-unicode | 1.0.1 | BSD-2-Clause | none |
| dompurify | 3.3.3 | (MPL-2.0 OR Apache-2.0) | `node_modules/dompurify/LICENSE` |
| dotenv | 16.6.1 | BSD-2-Clause | `node_modules/dotenv/LICENSE` |
| drizzle-orm | 0.38.4 | Apache-2.0 | none |
| duck | 0.1.12 | BSD | `node_modules/duck/LICENSE` |
| dunder-proto | 1.0.1 | MIT | `node_modules/dunder-proto/LICENSE` |
| ecdsa-sig-formatter | 1.0.11 | Apache-2.0 | `node_modules/ecdsa-sig-formatter/LICENSE` |
| ee-first | 1.1.1 | MIT | `node_modules/ee-first/LICENSE` |
| emoji-regex | 8.0.0 | MIT | `node_modules/emoji-regex/LICENSE-MIT.txt` |
| encodeurl | 2.0.0 | MIT | `node_modules/encodeurl/LICENSE` |
| end-of-stream | 1.4.5 | MIT | `node_modules/end-of-stream/LICENSE` |
| entities | 4.5.0 | BSD-2-Clause | `node_modules/entities/LICENSE` |
| es-define-property | 1.0.1 | MIT | `node_modules/es-define-property/LICENSE` |
| es-errors | 1.3.0 | MIT | `node_modules/es-errors/LICENSE` |
| es-object-atoms | 1.1.1 | MIT | `node_modules/es-object-atoms/LICENSE` |
| escape-html | 1.0.3 | MIT | `node_modules/escape-html/LICENSE` |
| escape-string-regexp | 4.0.0 | MIT | `node_modules/escape-string-regexp/license` |
| etag | 1.8.1 | MIT | `node_modules/etag/LICENSE` |
| expand-template | 2.0.3 | (MIT OR WTFPL) | `node_modules/expand-template/LICENSE` |
| express | 4.22.1 | MIT | `node_modules/express/LICENSE` |
| fast-png | 6.4.0 | MIT | `node_modules/fast-png/LICENSE` |
| fflate | 0.8.2 | MIT | `node_modules/fflate/LICENSE` |
| finalhandler | 1.3.2 | MIT | `node_modules/finalhandler/LICENSE` |
| forwarded | 0.2.0 | MIT | `node_modules/forwarded/LICENSE` |
| fresh | 0.5.2 | MIT | `node_modules/fresh/LICENSE` |
| fs-constants | 1.0.0 | MIT | `node_modules/fs-constants/LICENSE` |
| fs-minipass | 2.1.0 | ISC | `node_modules/fs-minipass/LICENSE` |
| fs.realpath | 1.0.0 | ISC | `node_modules/fs.realpath/LICENSE` |
| function-bind | 1.1.2 | MIT | `node_modules/function-bind/LICENSE` |
| gauge | 3.0.2 | ISC | `node_modules/gauge/LICENSE` |
| get-intrinsic | 1.3.0 | MIT | `node_modules/get-intrinsic/LICENSE` |
| get-proto | 1.0.1 | MIT | `node_modules/get-proto/LICENSE` |
| github-from-package | 0.0.0 | MIT | `node_modules/github-from-package/LICENSE` |
| glob | 7.2.3 | ISC | `node_modules/glob/LICENSE` |
| gopd | 1.2.0 | MIT | `node_modules/gopd/LICENSE` |
| has-symbols | 1.1.0 | MIT | `node_modules/has-symbols/LICENSE` |
| has-unicode | 2.0.1 | ISC | `node_modules/has-unicode/LICENSE` |
| hasown | 2.0.2 | MIT | `node_modules/hasown/LICENSE` |
| html2canvas | 1.4.1 | MIT | `node_modules/html2canvas/LICENSE` |
| http-errors | 2.0.1 | MIT | `node_modules/http-errors/LICENSE` |
| https-proxy-agent | 5.0.1 | MIT | none |
| iconv-lite | 0.4.24 | MIT | `node_modules/iconv-lite/LICENSE` |
| ieee754 | 1.2.1 | BSD-3-Clause | `node_modules/ieee754/LICENSE` |
| immediate | 3.0.6 | MIT | `node_modules/immediate/LICENSE.txt` |
| inflight | 1.0.6 | ISC | `node_modules/inflight/LICENSE` |
| inherits | 2.0.4 | ISC | `node_modules/inherits/LICENSE` |
| ini | 1.3.8 | ISC | `node_modules/ini/LICENSE` |
| iobuffer | 5.4.0 | MIT | `node_modules/iobuffer/LICENSE` |
| ipaddr.js | 1.9.1 | MIT | `node_modules/ipaddr.js/LICENSE` |
| is-fullwidth-code-point | 3.0.0 | MIT | `node_modules/is-fullwidth-code-point/license` |
| isarray | 1.0.0 | MIT | none |
| isomorphic.js | 0.2.5 | MIT | `node_modules/isomorphic.js/LICENSE` |
| jsonwebtoken | 9.0.3 | MIT | `node_modules/jsonwebtoken/LICENSE` |
| jspdf | 4.2.0 | MIT | `node_modules/jspdf/LICENSE` |
| jszip | 3.10.1 | (MIT OR GPL-3.0-or-later) | `node_modules/jszip/LICENSE.markdown` |
| jwa | 2.0.1 | MIT | `node_modules/jwa/LICENSE` |
| jws | 4.0.1 | MIT | `node_modules/jws/LICENSE` |
| kleur | 4.1.5 | MIT | `node_modules/kleur/license` |
| lib0 | 0.2.117 | MIT | `node_modules/lib0/LICENSE` |
| lie | 3.3.0 | MIT | `node_modules/lie/license.md` |
| linkify-it | 5.0.0 | MIT | `node_modules/linkify-it/LICENSE` |
| linkifyjs | 4.3.2 | MIT | `node_modules/linkifyjs/LICENSE` |
| lodash.includes | 4.3.0 | MIT | `node_modules/lodash.includes/LICENSE` |
| lodash.isboolean | 3.0.3 | MIT | `node_modules/lodash.isboolean/LICENSE` |
| lodash.isinteger | 4.0.4 | MIT | `node_modules/lodash.isinteger/LICENSE` |
| lodash.isnumber | 3.0.3 | MIT | `node_modules/lodash.isnumber/LICENSE` |
| lodash.isplainobject | 4.0.6 | MIT | `node_modules/lodash.isplainobject/LICENSE` |
| lodash.isstring | 4.0.1 | MIT | `node_modules/lodash.isstring/LICENSE` |
| lodash.once | 4.1.1 | MIT | `node_modules/lodash.once/LICENSE` |
| lop | 0.4.2 | BSD-2-Clause | `node_modules/lop/LICENSE` |
| make-dir | 3.1.0 | MIT | `node_modules/make-dir/license` |
| mammoth | 1.12.0 | BSD-2-Clause | `node_modules/mammoth/LICENSE` |
| markdown-it | 14.1.1 | MIT | `node_modules/markdown-it/LICENSE` |
| math-intrinsics | 1.1.0 | MIT | `node_modules/math-intrinsics/LICENSE` |
| mdurl | 2.0.0 | MIT | `node_modules/mdurl/LICENSE` |
| media-typer | 0.3.0 | MIT | `node_modules/media-typer/LICENSE` |
| merge-descriptors | 1.0.3 | MIT | `node_modules/merge-descriptors/LICENSE` |
| methods | 1.1.2 | MIT | `node_modules/methods/LICENSE` |
| mime | 1.6.0 | MIT | `node_modules/mime/LICENSE` |
| mime-db | 1.52.0 | MIT | `node_modules/mime-db/LICENSE` |
| mime-types | 2.1.35 | MIT | `node_modules/mime-types/LICENSE` |
| mimic-response | 3.1.0 | MIT | `node_modules/mimic-response/license` |
| minimatch | 3.1.5 | ISC | `node_modules/minimatch/LICENSE` |
| minimist | 1.2.8 | MIT | `node_modules/minimist/LICENSE` |
| minipass | 3.3.6 | ISC | `node_modules/minizlib/node_modules/minipass/LICENSE` |
| minipass | 5.0.0 | ISC | `node_modules/minipass/LICENSE` |
| minizlib | 2.1.2 | MIT | `node_modules/minizlib/LICENSE` |
| mkdirp | 0.5.6 | MIT | `node_modules/mkdirp/LICENSE` |
| mkdirp | 1.0.4 | MIT | `node_modules/tar/node_modules/mkdirp/LICENSE` |
| mkdirp-classic | 0.5.3 | MIT | `node_modules/mkdirp-classic/LICENSE` |
| ms | 2.0.0 | MIT | `node_modules/send/node_modules/debug/node_modules/ms/license.md` |
| ms | 2.1.3 | MIT | `node_modules/ms/license.md` |
| multer | 1.4.5-lts.2 | MIT | `node_modules/multer/LICENSE` |
| napi-build-utils | 2.0.0 | MIT | `node_modules/napi-build-utils/LICENSE` |
| negotiator | 0.6.3 | MIT | `node_modules/negotiator/LICENSE` |
| node-abi | 3.88.0 | MIT | `node_modules/node-abi/LICENSE` |
| node-addon-api | 5.1.0 | MIT | `node_modules/node-addon-api/LICENSE.md` |
| node-addon-api | 7.1.1 | MIT | `node_modules/canvas/node_modules/node-addon-api/LICENSE.md` |
| node-fetch | 2.7.0 | MIT | `node_modules/node-fetch/LICENSE.md` |
| nodemailer | 8.0.4 | MIT-0 | `node_modules/nodemailer/LICENSE` |
| nopt | 5.0.0 | ISC | `node_modules/nopt/LICENSE` |
| npmlog | 5.0.1 | ISC | `node_modules/npmlog/LICENSE` |
| object-assign | 4.1.1 | MIT | `node_modules/object-assign/license` |
| object-inspect | 1.13.4 | MIT | `node_modules/object-inspect/LICENSE` |
| on-finished | 2.4.1 | MIT | `node_modules/on-finished/LICENSE` |
| once | 1.4.0 | ISC | `node_modules/once/LICENSE` |
| option | 0.2.4 | BSD-2-Clause | `node_modules/option/LICENSE` |
| orderedmap | 2.1.1 | MIT | `node_modules/orderedmap/LICENSE` |
| pako | 1.0.11 | (MIT AND Zlib) (flagged) | `node_modules/jszip/node_modules/pako/LICENSE` |
| pako | 2.1.0 | (MIT AND Zlib) (flagged) | `node_modules/pako/LICENSE` |
| parseurl | 1.3.3 | MIT | `node_modules/parseurl/LICENSE` |
| path-is-absolute | 1.0.1 | MIT | `node_modules/path-is-absolute/license` |
| path-to-regexp | 0.1.12 | MIT | `node_modules/path-to-regexp/LICENSE` |
| pdf-parse | 2.4.5 | Apache-2.0 | `node_modules/pdf-parse/LICENSE` |
| pdfjs-dist | 5.4.296 | Apache-2.0 | `node_modules/pdfjs-dist/LICENSE` |
| performance-now | 2.1.0 | MIT | `node_modules/performance-now/license.txt` |
| pg | 8.20.0 | MIT | `node_modules/pg/LICENSE` |
| pg-cloudflare | 1.3.0 | MIT | `node_modules/pg-cloudflare/LICENSE` |
| pg-connection-string | 2.12.0 | MIT | `node_modules/pg-connection-string/LICENSE` |
| pg-int8 | 1.0.1 | ISC | `node_modules/pg-int8/LICENSE` |
| pg-pool | 3.13.0 | MIT | `node_modules/pg-pool/LICENSE` |
| pg-protocol | 1.13.0 | MIT | `node_modules/pg-protocol/LICENSE` |
| pg-types | 2.2.0 | MIT | none |
| pgpass | 1.0.5 | MIT | none |
| postgres-array | 2.0.0 | MIT | `node_modules/postgres-array/license` |
| postgres-bytea | 1.0.1 | MIT | `node_modules/postgres-bytea/license` |
| postgres-date | 1.0.7 | MIT | `node_modules/postgres-date/license` |
| postgres-interval | 1.2.0 | MIT | `node_modules/postgres-interval/license` |
| prebuild-install | 7.1.3 | MIT | `node_modules/prebuild-install/LICENSE` |
| process-nextick-args | 2.0.1 | MIT | `node_modules/process-nextick-args/license.md` |
| prosemirror-changeset | 2.4.0 | MIT | `node_modules/prosemirror-changeset/LICENSE` |
| prosemirror-collab | 1.3.1 | MIT | `node_modules/prosemirror-collab/LICENSE` |
| prosemirror-commands | 1.7.1 | MIT | `node_modules/prosemirror-commands/LICENSE` |
| prosemirror-dropcursor | 1.8.2 | MIT | `node_modules/prosemirror-dropcursor/LICENSE` |
| prosemirror-gapcursor | 1.4.1 | MIT | `node_modules/prosemirror-gapcursor/LICENSE` |
| prosemirror-history | 1.5.0 | MIT | `node_modules/prosemirror-history/LICENSE` |
| prosemirror-inputrules | 1.5.1 | MIT | `node_modules/prosemirror-inputrules/LICENSE` |
| prosemirror-keymap | 1.2.3 | MIT | `node_modules/prosemirror-keymap/LICENSE` |
| prosemirror-markdown | 1.13.4 | MIT | `node_modules/prosemirror-markdown/LICENSE` |
| prosemirror-menu | 1.3.0 | MIT | `node_modules/prosemirror-menu/LICENSE` |
| prosemirror-model | 1.25.4 | MIT | `node_modules/prosemirror-model/LICENSE` |
| prosemirror-schema-basic | 1.2.4 | MIT | `node_modules/prosemirror-schema-basic/LICENSE` |
| prosemirror-schema-list | 1.5.1 | MIT | `node_modules/prosemirror-schema-list/LICENSE` |
| prosemirror-state | 1.4.4 | MIT | `node_modules/prosemirror-state/LICENSE` |
| prosemirror-tables | 1.8.5 | MIT | `node_modules/prosemirror-tables/LICENSE` |
| prosemirror-trailing-node | 3.0.0 | MIT | `node_modules/prosemirror-trailing-node/LICENSE` |
| prosemirror-transform | 1.11.0 | MIT | `node_modules/prosemirror-transform/LICENSE` |
| prosemirror-view | 1.41.7 | MIT | `node_modules/prosemirror-view/LICENSE` |
| proxy-addr | 2.0.7 | MIT | `node_modules/proxy-addr/LICENSE` |
| pump | 3.0.4 | MIT | `node_modules/pump/LICENSE` |
| punycode.js | 2.3.1 | MIT | `node_modules/punycode.js/LICENSE-MIT.txt` |
| qs | 6.14.2 | BSD-3-Clause | `node_modules/qs/LICENSE.md` |
| raf | 3.4.1 | MIT | `node_modules/raf/LICENSE` |
| range-parser | 1.2.1 | MIT | `node_modules/range-parser/LICENSE` |
| raw-body | 2.5.3 | MIT | `node_modules/raw-body/LICENSE` |
| rc | 1.2.8 | (BSD-2-Clause OR MIT OR Apache-2.0) | `node_modules/rc/LICENSE.APACHE2`, `node_modules/rc/LICENSE.BSD`, `node_modules/rc/LICENSE.MIT` |
| readable-stream | 2.3.8 | MIT | `node_modules/readable-stream/LICENSE` |
| readable-stream | 3.6.2 | MIT | `node_modules/tar-stream/node_modules/readable-stream/LICENSE` |
| regenerator-runtime | 0.13.11 | MIT | `node_modules/regenerator-runtime/LICENSE` |
| rgbcolor | 1.0.1 | MIT OR SEE LICENSE IN FEEL-FREE.md | `node_modules/rgbcolor/LICENSE.md` |
| rimraf | 3.0.2 | ISC | `node_modules/rimraf/LICENSE` |
| rope-sequence | 1.3.4 | MIT | `node_modules/rope-sequence/LICENSE` |
| safe-buffer | 5.1.2 | MIT | `node_modules/string_decoder/node_modules/safe-buffer/LICENSE` |
| safe-buffer | 5.2.1 | MIT | `node_modules/safe-buffer/LICENSE` |
| safer-buffer | 2.1.2 | MIT | `node_modules/safer-buffer/LICENSE` |
| semver | 6.3.1 | ISC | `node_modules/make-dir/node_modules/semver/LICENSE` |
| semver | 7.7.4 | ISC | `node_modules/semver/LICENSE` |
| send | 0.19.2 | MIT | `node_modules/send/LICENSE` |
| serve-static | 1.16.3 | MIT | `node_modules/serve-static/LICENSE` |
| set-blocking | 2.0.0 | ISC | `node_modules/set-blocking/LICENSE.txt` |
| setimmediate | 1.0.5 | MIT | `node_modules/setimmediate/LICENSE.txt` |
| setprototypeof | 1.2.0 | ISC | `node_modules/setprototypeof/LICENSE` |
| sharp | 0.34.5 | Apache-2.0 | `node_modules/sharp/LICENSE` |
| side-channel | 1.1.0 | MIT | `node_modules/side-channel/LICENSE` |
| side-channel-list | 1.0.0 | MIT | `node_modules/side-channel-list/LICENSE` |
| side-channel-map | 1.0.1 | MIT | `node_modules/side-channel-map/LICENSE` |
| side-channel-weakmap | 1.0.2 | MIT | `node_modules/side-channel-weakmap/LICENSE` |
| signal-exit | 3.0.7 | ISC | `node_modules/signal-exit/LICENSE.txt` |
| simple-concat | 1.0.1 | MIT | `node_modules/simple-concat/LICENSE` |
| simple-get | 4.0.1 | MIT | `node_modules/simple-get/LICENSE` |
| split2 | 4.2.0 | ISC | `node_modules/split2/LICENSE` |
| sprintf-js | 1.0.3 | BSD-3-Clause | `node_modules/sprintf-js/LICENSE` |
| stackblur-canvas | 2.7.0 | MIT | `node_modules/stackblur-canvas/LICENSE-MIT.txt` |
| statuses | 2.0.2 | MIT | `node_modules/statuses/LICENSE` |
| streamsearch | 1.1.0 | MIT | `node_modules/streamsearch/LICENSE` |
| string_decoder | 1.1.1 | MIT | `node_modules/string_decoder/LICENSE` |
| string-width | 4.2.3 | MIT | `node_modules/string-width/license` |
| strip-ansi | 6.0.1 | MIT | `node_modules/strip-ansi/license` |
| strip-json-comments | 2.0.1 | MIT | `node_modules/strip-json-comments/license` |
| svg-pathdata | 6.0.3 | MIT | `node_modules/svg-pathdata/LICENSE` |
| tar | 6.2.1 | ISC | `node_modules/tar/LICENSE` |
| tar-fs | 2.1.4 | MIT | `node_modules/tar-fs/LICENSE` |
| tar-stream | 2.2.0 | MIT | `node_modules/tar-stream/LICENSE` |
| text-segmentation | 1.0.3 | MIT | `node_modules/text-segmentation/LICENSE` |
| toidentifier | 1.0.1 | MIT | `node_modules/toidentifier/LICENSE` |
| tr46 | 0.0.3 | MIT | none |
| tslib | 2.8.1 | 0BSD | `node_modules/tslib/LICENSE.txt` |
| tunnel-agent | 0.6.0 | Apache-2.0 | `node_modules/tunnel-agent/LICENSE` |
| type-is | 1.6.18 | MIT | `node_modules/type-is/LICENSE` |
| typedarray | 0.0.6 | MIT | `node_modules/typedarray/LICENSE` |
| uc.micro | 2.1.0 | MIT | `node_modules/uc.micro/LICENSE.txt` |
| underscore | 1.13.8 | MIT | `node_modules/underscore/LICENSE` |
| undici-types | 7.18.2 | MIT | `node_modules/undici-types/LICENSE` |
| unpipe | 1.0.0 | MIT | `node_modules/unpipe/LICENSE` |
| util-deprecate | 1.0.2 | MIT | `node_modules/util-deprecate/LICENSE` |
| utils-merge | 1.0.1 | MIT | `node_modules/utils-merge/LICENSE` |
| utrie | 1.0.2 | MIT | `node_modules/utrie/LICENSE` |
| uuid | 11.1.0 | MIT | `node_modules/uuid/LICENSE.md` |
| vary | 1.1.2 | MIT | `node_modules/vary/LICENSE` |
| w3c-keyname | 2.2.8 | MIT | `node_modules/w3c-keyname/LICENSE` |
| webidl-conversions | 3.0.1 | BSD-2-Clause | `node_modules/webidl-conversions/LICENSE.md` |
| whatwg-url | 5.0.0 | MIT | `node_modules/whatwg-url/LICENSE.txt` |
| wide-align | 1.1.5 | ISC | `node_modules/wide-align/LICENSE` |
| wrappy | 1.0.2 | ISC | `node_modules/wrappy/LICENSE` |
| ws | 8.23.1 | MIT | `node_modules/ws/LICENSE` |
| xmlbuilder | 10.1.1 | MIT | `node_modules/xmlbuilder/LICENSE` |
| xtend | 4.0.2 | MIT | `node_modules/xtend/LICENSE` |
| y-prosemirror | 1.3.7 | MIT | `node_modules/y-prosemirror/LICENSE` |
| y-protocols | 1.0.7 | MIT | `node_modules/y-protocols/LICENSE` |
| yallist | 4.0.0 | ISC | `node_modules/yallist/LICENSE` |
| yjs | 13.6.29 | MIT | `node_modules/yjs/LICENSE` |
| zod | 3.25.76 | MIT | `node_modules/zod/LICENSE` |

<!-- END GENERATED: npm packages -->

For the packages above that have no licence file of their own, these are the texts of the
licences they state (the copyright holder is the package's author, named in its `package.json`):

MIT:

```text
Permission is hereby granted, free of charge, to any person obtaining a copy of this software
and associated documentation files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or
substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING
BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

ISC:

```text
Permission to use, copy, modify, and/or distribute this software for any purpose with or
without fee is hereby granted, provided that the above copyright notice and this permission
notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS
SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE
AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT,
NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THIS SOFTWARE.
```

## Development tools (not part of the app)

The end-to-end scripts in `Tools/*.mjs` are developer tools run with Node against a local
server. They do not vendor anything: at run time they load these packages from the
`node_modules` of a local checkout of the server repository (videoproducer), where they are
installed under their own licenses:

| Package | Used by | License |
|---|---|---|
| [Yjs](https://github.com/yjs/yjs) | `bridge-e2e`, `security-e2e`, `screenplay-e2e`, `snapshot-e2e` | MIT |
| [y-websocket](https://github.com/yjs/y-websocket) | `bridge-e2e`, `security-e2e` | MIT |
| [@hocuspocus/provider](https://github.com/ueberdosis/hocuspocus) | `security-e2e`, `screenplay-e2e`, `snapshot-e2e` | MIT |
| [ws](https://github.com/websockets/ws) | all four | MIT |

Building the app also uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) (MIT) to generate
the Xcode project; it is a build tool and nothing of it ends up in the app. Sparkle's command-line
tools (above) are likewise only used to make releases.
Node.js and ffmpeg, which `Tools/fetch-node.sh` and `Tools/build-ffmpeg.sh` put in the gitignored
`Vendor/`, are described above: they ship.

## AI models

Flimmer contains **no AI models and no model weights**. Image, video, voice and text generation
are remote services (for example fal.ai, OpenAI, Replicate, OpenRouter, ElevenLabs and Google AI).
They are called by the Flimmer server, with **the user's own API keys**: the user's own
self-hosted server, or the local helper on the user's Mac, never a service run by the author.
Use of those services is governed by each provider's own terms.

## The server

The Flimmer server is a separate project with its own repository and license notices:
[flimmer-server](https://github.com/fltman/flimmer-server) (MIT). A user either hosts their own
server, or lets the app run it as the local helper described above.
