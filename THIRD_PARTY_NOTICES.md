# Third-Party Notices

OpenNote's own source code is licensed under the Apache License 2.0. See
[LICENSE](LICENSE) and [NOTICE](NOTICE).

This file lists third-party components and assets that are **not** covered by
that license. Their original licenses continue to apply. When redistributing
OpenNote, keep this file and the relevant files in [licenses/](licenses/).

## Bundled assets

### Feather Icons

Some SVG icons under `assets/svg/` are derived from Feather Icons.

- Copyright (c) 2013-2023 Cole Bemis
- License: MIT
- Full text: [licenses/Feather-MIT.txt](licenses/Feather-MIT.txt)
- Upstream: https://feathericons.com/

### Fonts

The app bundles these fonts as separate font software. They are **not** covered
by Apache-2.0:

| Font | Copyright | License |
|---|---|---|
| Noto Sans SC | Copyright 2014-2021 Adobe, Reserved Font Name "Source" | OFL-1.1 |
| Noto Emoji | Copyright 2013 Google LLC | OFL-1.1 |
| JetBrains Mono | Copyright 2020 The JetBrains Mono Project Authors | OFL-1.1 |

Full license text: [licenses/OFL-1.1.txt](licenses/OFL-1.1.txt). The per-font
notices are in [assets/fonts/FONT-NOTICES.md](assets/fonts/FONT-NOTICES.md).

The OFL permits bundling and redistribution of the fonts, but does not permit
selling the fonts by themselves. Modified versions must follow the OFL's
Reserved Font Name rules.

## Dart and Flutter packages

The app uses Flutter and Dart packages under MIT, BSD-3-Clause, Apache-2.0 and
similar permissive licenses. Flutter's build includes their license texts in
the generated `NOTICES.Z` inside the app bundle.

One transitive Linux package, `dbus` 0.7.15, is licensed under MPL-2.0. It is
used unmodified through `tray_manager`. Its full license text is in
[licenses/MPL-2.0.txt](licenses/MPL-2.0.txt). If you modify MPL-covered files,
you must make the modified source available under MPL-2.0.

## Python engine

Direct dependencies:

| Package | License |
|---|---|
| FastAPI | MIT |
| Uvicorn | BSD-3-Clause |
| NumPy | BSD-3-Clause and other permissive licenses |
| ONNX Runtime | MIT |
| Tokenizers | Apache-2.0 |
| pypdf | BSD-3-Clause |
| pdfplumber | MIT |
| pdfminer.six | MIT |
| pypdfium2 | Apache-2.0 OR BSD-3-Clause |
| Pillow | MIT-CMU |
| cryptography | Apache-2.0 OR BSD-3-Clause |
| python-docx | MIT |
| python-pptx | MIT |
| MCP Python SDK | MIT |

Transitive dependencies are predominantly MIT, BSD, Apache-2.0, PSF-2.0 and PDFium/BSD-compatible licenses.
Two are MPL-2.0: `certifi` and `tqdm` (`tqdm` is MPL-2.0 AND MIT). Their
license text is in [licenses/MPL-2.0.txt](licenses/MPL-2.0.txt).

PyInstaller is a build tool licensed under GPL-2.0-or-later with a special
exception that permits building and distributing bundled programs, including
commercial ones. Its bootloader is therefore not a reason to license OpenNote
under GPL.

The Python engine is built as a PyInstaller one-file binary. Before publishing
a binary, include the license notices of the bundled Python packages. The
`dist-info` directories in the build environment contain the authoritative
copyright and license files.

## Runtime-downloaded tools and models

OpenNote can invoke separately installed tools such as `ffmpeg`, `yt-dlp` and
local AI models. They are not part of this repository and are not relicensed by
OpenNote:

- `yt-dlp`: Unlicense
- `ffmpeg`: LGPL or GPL depending on the build
- AI models and provider logos: their own model licenses and trademarks

## Bundled whisper.cpp runtime

macOS and Windows builds ship a whisper.cpp runtime in `assets/whisper/`,
compiled from the upstream `v1.9.6` tag:

- `whisper.cpp`: MIT. The upstream license text is copied to
  `assets/whisper/WHISPER-LICENSE.txt` at build time and bundled with the app.
- macOS builds link Metal through ggml; Windows builds use the CPU backend and
  ship the per-ISA ggml CPU backend DLLs.

The whisper models themselves are still downloaded at runtime and keep their
own licenses.

## Trademarks

The OpenNote name, logo and app icon are trademarks. They are not licensed
under Apache-2.0. See [TRADEMARK.md](TRADEMARK.md).

Third-party product names and logos shown in the app are trademarks of their
respective owners. They are used only to identify the services they represent.
