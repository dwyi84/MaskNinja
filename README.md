# MaskNinja

A featherweight **macOS PDF redaction app** for Apple Silicon. Drag and drop a searchable PDF onto the app icon or window, find sensitive terms with fuzzy matching (including line-wrapped words), and **irreversibly** white-out or replace them from the PDF content stream before uploading to Gemini, ChatGPT, or other AI tools. 🥷

[![Swift](https://img.shields.io/badge/Swift-6.0-orange?logo=swift)](https://swift.org)
[![Platform](https://img.shields.io/badge/macOS-14%2B-1f6feb?logo=apple&logoColor=white)](#)
[![Architecture](https://img.shields.io/badge/Apple%20Silicon-arm64-purple)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

<p align="center">
  <a href="assets/maskninja-promo.mp4">
    <img width="640" alt="MaskNinja Demo Video" src="assets/maskninja-promo.gif" />
  </a>
  <br />
  <sub>Demo preview · <a href="assets/maskninja-promo.mp4">Watch full HD MP4</a></sub>
</p>

## Features

- **True Irreversible Redaction** — Unlike annotation-only tools, MaskNinja removes target glyph operators directly from the PDF content stream so masked words are **non-searchable** and cannot be extracted by AI models, while keeping the rest of your document's text and fonts intact.
- **Line-Wrap Aware** — Words split across lines (e.g. `주식회사 멜리사\n소프트`) are indexed with per-character bounding boxes and redacted across multi-line segments.
- **Hybrid Fuzzy Search** — Search `'주식회사 멜리사소프트'` to match `'주식회사멜리사소프트'`, `'멜리사'`, `'주식회사 멜리사'`, plus adjustable similarity threshold, multi-keyword presets, and one-click PII regexes (Korean RRN, phone numbers, emails, account/card numbers).
- **Notepad++-Style Find & Replace** — `Find All`, `Find Next`, `Replace`, `Replace All`, and a clickable results list with page number, similarity %, and context snippet. Leave Replace empty for clean whiteout (or toggle black box).
- **Drag & Drop + Multi-Window** — Drop a PDF onto the Dock/Finder app icon or directly onto the window. Supports `⌘Z` Undo/Redo and a **0-match verification badge**.
- **Metadata & Attachment Scrubber** — Saves to `<filename>_masked.pdf` (never overwrites your original) and strips Author, Title, Subject, XMP metadata, annotations, and embedded attachments.
- **In-App Updates** — Checks GitHub Releases automatically and lets you update and relaunch in place.

## Requirements

- macOS 14 (Sonoma) or later
- Apple Silicon (`arm64`)
- Xcode Command Line Tools (only if building from source)

## Installation

### Homebrew (recommended)

```bash
brew install --cask --no-quarantine dwyi84/tap/maskninja
```

`MaskNinja` is signed ad-hoc rather than notarized by Apple. Passing `--no-quarantine` skips the Gatekeeper warning on first launch. If you installed without `--no-quarantine` and macOS blocks the first launch, right-click **MaskNinja.app → Open** or run:

```bash
xattr -dr com.apple.quarantine "$HOME/Applications/MaskNinja.app"
```

### Build from source

```bash
git clone https://github.com/dwyi84/MaskNinja.git
cd MaskNinja
./build.sh
open dist/MaskNinja.app
```

## Privacy

MaskNinja runs 100% locally on your Mac. The only network request is the optional GitHub Releases check for updates. Your PDFs never leave your machine.

## License

MaskNinja's source code is released under the [MIT License](LICENSE).
MaskNinja embeds prebuilt [PDFium](https://pdfium.googlesource.com/pdfium/) binaries (`Apache-2.0`); see [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

### Releases

1. Bump `CFBundleShortVersionString` / `CFBundleVersion` in `Resources/Info.plist`, then run `./build.sh`.
2. Zip the bundle: `ditto -c -k --sequesterRsrc --keepParent dist/MaskNinja.app dist/MaskNinja-<version>.zip`.
3. Commit, tag `v<version>`, and push; create the GitHub release with the zip asset.
4. Update the Homebrew tap: `Scripts/update_cask.sh <version>`.

<p align="center">Crafted by MelissaSoft · Made with ❤️ on Apple Silicon.</p>
<p align="center">Copyright © 2026 Dawoon Yi / MelissaSoft</p>
