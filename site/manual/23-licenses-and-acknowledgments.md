# Licenses and acknowledgments

Flimmer is free and open source under the MIT License, and so is its server. It also comes with software that others wrote, each part under its own license. This page has the acknowledgments those licenses ask for, and says where the full notices are.

## Acknowledgments

This product includes software developed by Niels Provos.

This software is based in part on the work of the Independent JPEG Group.

Portions of this software are copyright © 2025 The FreeType Project (www.freetype.org). All rights reserved.

What each of them is for:

- **Niels Provos:** the Blowfish cipher and the bcrypt password hash from OpenBSD, which the Flimmer server uses (in the `bcrypt` package) to store the passwords of its accounts as hashes.
- **The Independent JPEG Group:** the JPEG code in libjpeg-turbo, which reads and writes JPEG images.
- **The FreeType Project:** FreeType, which draws text in the images the server makes.

## What comes with Flimmer

The app itself is built on macOS's own frameworks. Inside the app are also:

- **Sparkle** 2.10.1, which updates the app (MIT, with small parts under BSD 2-clause and zlib).
- **Node.js** 26.13.1, which runs the server on your Mac when you [work on this Mac](22-working-on-this-mac.md) (MIT, and the licenses of the libraries built into it, such as V8, libuv, OpenSSL, ICU and zlib).
- **ffmpeg and ffprobe** 8.1.3, an LGPL build from the official source, which render films and convert sound (GNU Lesser General Public License 2.1 or later).
- **The Flimmer server** (MIT) and the npm packages it needs, among them:
  - **PGlite**, PostgreSQL as WebAssembly, the database on this Mac;
  - **sharp** with **libvips** 8.17.3 and the libraries built into it, for images (LGPL 3.0 or later as a whole);
  - **canvas** with **cairo** 1.18.4, **pango**, **GLib**, **librsvg** and the other libraries it loads (LGPL 2.1 or later, LGPL 2.0 or later, MIT, BSD and others; cairo is under the LGPL 2.1 or the Mozilla Public License 1.1);
  - **@napi-rs/canvas**, which brings **Skia** (BSD 3-clause, and the licenses of the libraries built into it);
  - **pdf-parse**, which reads PDF screenplays through **pdf.js** (`pdfjs-dist`, Apache 2.0). pdf.js carries data of its own: the Liberation fonts (SIL Open Font License 1.1), Foxit's standard fonts (BSD 3-clause), Adobe's CMap files (BSD 3-clause), color profiles, and OpenJPEG (BSD 2-clause) and qcms (MIT) as WebAssembly.

  Most packages are under the MIT, ISC, BSD or Apache 2.0 licenses, and each is named in the full notices.

Nothing under the GPL or the AGPL comes with Flimmer.

## The full notices

The full notices name every part, its version and its license, and include the license texts:

- **In the app:** choose **Help › Licenses**. The window shows the notices; in a copy of Flimmer that can work on this Mac, the menu at its top, **Document**, also opens each license text: the overview, Node.js and its libraries, the GNU LGPL 2.1, the GNU GPL 3.0 (the text the LGPL 3.0 builds on), the Mozilla Public License 1.1 (cairo's other license), the Mozilla Public License 2.0 (of cssparser and the other Rust crates built into librsvg and Skia), the image libraries' licenses (FreeType, HarfBuzz, libpng, Skia and others) and ffmpeg's source and build.
- **In the app bundle:** the same texts are files in `Flimmer.app/Contents/Resources/licenses`, and every npm package has its own license file beside it in `Flimmer.app/Contents/Resources/server/node_modules`.
- **In the source code:** the file `THIRD_PARTY_NOTICES.md` and the folder `Licenses` at the top of Flimmer's repository, [github.com/fltman/flimmer](https://github.com/fltman/flimmer).

## Source code of the LGPL parts

For the parts under the GNU Lesser General Public License (ffmpeg; cairo, pango, GLib and the other LGPL libraries of canvas; libvips and the LGPL libraries in it), Brattoo AB, the company that signs Flimmer, publishes the source code beside each download of Flimmer, at `https://flimmer.brattoo.com/releases/lgpl-sources/`, and sends it on request for three years after each release: ask in an issue at [github.com/fltman/flimmer](https://github.com/fltman/flimmer). The notices say exactly which file belongs to which library. Flimmer does not change these libraries, and each of them is a separate file in the app that can be replaced by another build of the same library.
