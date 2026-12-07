<div align="center">

<img src="docs/msnip-icon.png" width="112" alt="MSnip icon">

# MSnip

**A native macOS screenshot & translation tool in about 3 MB**

**≈ Snipaste-style capture & pins + Bob-style selection translation + scrolling capture, recording and offline OCR**

Capture & annotate · Pin to desktop · Scrolling capture · Shelf & collage · GIF / MP4 recording · OCR · Translation · Math to LaTeX<br/>
All in one menu bar app. Captures stay on your Mac by default; source-available and free for personal use.

<p>
  <a href="https://github.com/xy-tuoren/MSnip/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/xy-tuoren/MSnip?style=flat-square&label=release&color=0C6EF3"></a>
  <a href="https://github.com/xy-tuoren/MSnip/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/xy-tuoren/MSnip/ci.yml?style=flat-square&label=CI"></a>
  <a href="https://github.com/xy-tuoren/MSnip/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/xy-tuoren/MSnip?style=flat-square&color=E3B341"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="App size about 3 MB" src="https://img.shields.io/badge/app_size-~3_MB-6366F1?style=flat-square">
  <img alt="Idle CPU 0%" src="https://img.shields.io/badge/idle_CPU-0%25-0EA5E9?style=flat-square">
  <img alt="Zero dependencies" src="https://img.shields.io/badge/dependencies-0-10B981?style=flat-square">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-PolyForm_Noncommercial-D97706?style=flat-square"></a>
  <a href="https://linux.do/"><img alt="LINUX DO" src="https://img.shields.io/badge/LINUX_DO-Community-1677FF?style=flat-square"></a>
</p>

[**🌐 Website**](https://msnip.online/?lang=en) · [**⬇️ Download**](https://github.com/xy-tuoren/MSnip/releases/latest) · [Install](#install) · [In action](#see-it-in-action) · [Features](#features) · [Comparison](#how-it-compares) · [Shortcuts](#keyboard-shortcuts) · [FAQ](#faq) · [简体中文](README_ZH.md)

</div>

<br/>

[![Press ⌥A to capture a TypeScript error, mark the failing expression with a box, an arrow and a note, copy it, then press ⌘V in Terminal to paste the screenshot's file path](docs/showcase/hero-en.gif)](docs/showcase/README.md)

<p align="center"><sub>Capture and mark up an error, copy it, and <code>⌘V</code> in a terminal pastes the image path for Claude Code or Codex to read; in chat apps and documents, <code>⌘V</code> pastes the image itself. <a href="docs/showcase/README.md">More workflows</a></sub></p>

## Install

### Homebrew (recommended — picks the right chip & skips quarantine prompts)

```bash
brew tap xy-tuoren/msnip https://github.com/xy-tuoren/MSnip
brew install --cask xy-tuoren/msnip/msnip
```

Upgrade later with `brew upgrade --cask msnip` (on Homebrew 7+, if an upgrade complains about an untrusted tap, run `brew trust xy-tuoren/msnip` once).

### Direct download

Download from [Releases](https://github.com/xy-tuoren/MSnip/releases/latest) (check Apple menu › About This Mac: "Apple M…" means Apple silicon, "Intel" means Intel):

- `MSnip-v*-macOS-arm64.zip`: Apple silicon (M1 and later, ~1.5 MB zip / ~3 MB unpacked)
- `MSnip-v*-macOS-x86_64.zip`: Intel Macs (~1.7 MB zip / 3.8 MB unpacked)

Unzip and drag into Applications. Because the app is not notarized by Apple yet, if macOS says it is damaged or from an unidentified developer on first launch, run `xattr -cr /Applications/MSnip.app` once. Future updates can be installed directly in-app with one click from the menu bar or Settings (with SHA-256 and signature verification), without re-downloading in a browser or running `xattr` again.

> [!IMPORTANT]
> The only official sources are GitHub Releases and Homebrew. MSnip is free for personal use; if you paid for it anywhere, ask the seller for a refund.

**Requirements & permissions**: macOS 14 Sonoma or later on Apple silicon or Intel (Apple offline translation requires macOS 15+; on macOS 12–13 use [v0.9.4](https://github.com/xy-tuoren/MSnip/releases/tag/v0.9.4)). **Screen Recording** is required; **Accessibility** is optional. It enables control-level snapping, auto-scroll in scrolling capture, priority over conflicting shortcuts, detecting IDE terminals, and grabbing selected text and pasting translations back for text translation. It also lets `Esc` and other keys work in scrolling capture, delayed capture, recording and the shelf while another app is in front, and closes an open menu after you capture it. Without it, these features are unavailable; capturing, pinning, recording and OCR still work. UI supports English and 简体中文.

<details>
<summary><b>Build from source (optional)</b></summary>

Requires the Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/xy-tuoren/MSnip.git
cd MSnip
bash scripts/install.sh --rebuild
```

If you rebuild often, run `bash scripts/setup-cert.sh` once to create a persistent local signing certificate so updates keep your Screen Recording and Accessibility permissions.

</details>

## See it in action

Recorded live on macOS using [msnip.online](https://msnip.online/?lang=en) plus sample code and config files. [Full bilingual gallery](docs/showcase/README.md) · [Download the 7 translation clips (MP4s in a ZIP)](docs/showcase/outputs/translation-clips.zip?raw=true)

<table>
  <tr>
    <td width="50%" valign="top">
      <a id="translate-in-place"></a>
      <b>Translate in place</b><br/>
      <sub>Select Chinese text and press <code>Y</code> to paint Apple offline English translation right over the original background; hold to compare.</sub><br/><br/>
      <a href="docs/showcase/translate-in-place-en.gif"><img src="docs/showcase/translate-in-place-en.gif" width="100%" alt="Selecting the Chinese FAQ on msnip.online and pressing Y translates it cleanly into English right in place"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="side-by-side-translation"></a>
      <b>Translate a screenshot side by side</b><br/>
      <sub>Press <code>⌥Y</code> after selecting to open the dual-pane window: original image with Live Text on the left, source and translation on the right.</sub><br/><br/>
      <a href="docs/showcase/translate-side-by-side-en.gif"><img src="docs/showcase/translate-side-by-side-en.gif" width="100%" alt="MSnip dual-pane Text and Translation window showing the original image on the left and Apple offline English translation on the right"/></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="pin-to-desktop"></a>
      <b>Pin to desktop</b><br/>
      <sub>Press <code>P</code> to float any capture above all windows — stays visible as you switch pages, with smooth scroll-to-zoom, opacity and click-through.</sub><br/><br/>
      <a href="docs/showcase/pin-window-en.gif"><img src="docs/showcase/pin-window-en.gif" width="100%" alt="Capturing dark metric cards and pressing P pins them floating above the light FAQ page with scroll-wheel zoom"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="table-ocr"></a>
      <b>Table OCR to Markdown</b><br/>
      <sub>Select a table, press <code>T</code> for offline Apple Vision OCR, then click <b>Copy Table</b> to paste clean Markdown rows and columns.</sub><br/><br/>
      <a href="docs/showcase/table-ocr-en.gif"><img src="docs/showcase/table-ocr-en.gif" width="100%" alt="Selecting a shortcuts table and pressing T extracts all rows offline with a one-click Copy Table button"/></a>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="selection-translation"></a>
      <b>Translate selected text</b><br/>
      <sub>Drag across a sentence in TextEdit or Chrome and click the floating button to read the translation. <a href="#selection-button-help">What if the button doesn’t appear?</a></sub><br/><br/>
      <a href="docs/showcase/selection-translate-en.webp"><img src="docs/showcase/selection-translate-en.webp" width="100%" alt="Selecting a sentence in TextEdit and clicking the floating button opens the offline translation popup"/></a>
    </td>
    <td width="50%" valign="top">
      <a id="math-to-latex"></a>
      <b>Math to LaTeX</b><br/>
      <sub>Select an equation and press <code>⇧T</code>. Compare the original on the left against the rendered preview and LaTeX source on the right, then copy.</sub><br/><br/>
      <img src="docs/showcase/latex-en.gif" width="100%" alt="Select the softmax equation and press ⇧T: the result window shows the original, a rendered preview and the LaTeX source"/>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="one-click-redaction"></a>
      <b>One-click local redaction</b><br/>
      <sub>Select <code>cat .env</code> output and click Redact. API keys, emails and phone numbers are pixelated locally while variable names stay readable.</sub><br/><br/>
      <img src="docs/showcase/stills/redaction-en.png" width="100%" alt="The API key, email address and phone number in a terminal's .env output are pixelated"/>
    </td>
    <td width="50%" valign="top">
      <a id="scrolling-capture"></a>
      <b>Scrolling capture</b><br/>
      <sub>Press <code>⌥F</code> and scroll: all 18 stations stitch live on the right with the sticky header kept once. <a href="docs/showcase/outputs/trail-log.png">Full 832 × 1688 PNG</a></sub><br/><br/>
      <img src="docs/showcase/scrolling-capture.webp" width="100%" alt="The field log scrolls to station 18 as the preview grows, followed by the exported image"/>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="image-collage"></a>
      <b>Image collage &amp; merged PDF</b><br/>
      <sub>Switch three maps from a row to a two-column grid and save PNG, or choose <b>PDF Pages</b> to merge one image per page. <a href="docs/showcase/outputs/coast-atlas-en.png">Finished atlas</a></sub><br/><br/>
      <img src="docs/showcase/collage-en.webp" width="100%" alt="The three coastal maps switch from a horizontal strip to a two-column grid in the collage window before saving"/>
    </td>
    <td width="50%" valign="top">
      <a id="record-and-trim"></a>
      <b>Record and trim</b><br/>
      <sub>Press <code>⌥R</code> to record swatch changes, click the scissors to drag timeline handles and export MP4. <a href="docs/showcase/recording-test.zip?raw=true">Test page ZIP</a> · <a href="docs/showcase/outputs/swatch-recording-en.mp4?raw=true">Trimmed MP4</a></sub><br/><br/>
      <img src="docs/showcase/record-and-trim-en.webp" width="100%" alt="MSnip records the card changing from Moss to Copper to Indigo, then trims both ends on the timeline"/>
    </td>
  </tr>
</table>

<details>
<summary><b>More workflows (Draw while recording · Top Shelf · Menu bar · Browser selection)</b></summary>
<br/>
<table>
  <tr>
    <td width="50%" valign="top">
      <a id="draw-while-recording"></a>
      <b>Draw while recording</b><br/>
      <sub>Annotate live on screen (persistent or 2.6 s laser auto-fade) and bake strokes directly into the exported video.</sub><br/><br/>
      <img src="docs/showcase/recording-ink-en.webp" width="100%" alt="The recording pen circles the Indigo hex code, then the exported MP4 plays back the same stroke"/>
    </td>
    <td width="50%" valign="top">
      <a id="top-shelf"></a><a id="open-the-shelf-from-the-menu-bar"></a>
      <b>Top Shelf ordered selection</b><br/>
      <sub>Rest the pointer at the top screen edge to slide down the Shelf, then <code>⌘-click</code> cards in order for collage or PDF.</sub><br/><br/>
      <img src="docs/showcase/top-shelf-en.webp" width="100%" alt="The Shelf slides down and the three maps receive numbered badges in the order they are selected"/>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="find-recent-screenshots-in-the-menu-bar"></a><a id="menu-bar"></a>
      <b>Find recent screenshots in the menu bar</b><br/>
      <sub>Hover over <b>Recent Screenshots</b> to preview thumbnails, timestamps and pixel dimensions; click one to copy it.</sub><br/><br/>
      <img src="docs/showcase/menu-bar-en.webp" width="100%" alt="The pointer moves from Translate Text / Selection to Recent Screenshots, revealing three map thumbnails, timestamps and dimensions"/>
    </td>
    <td width="50%" valign="top">
      <a id="browser-selection"></a>
      <b>Browser selection translation</b><br/>
      <sub>Highlight text in Chrome and click the floating button beside the cursor to read the translation immediately.</sub><br/><br/>
      <img src="docs/showcase/selection-translate-browser.webp" width="100%" alt="Selecting a sentence in Chrome and clicking the floating button to translate"/>
    </td>
  </tr>
</table>
</details>

<details>
<summary><b>Preview Settings window (General · Shortcuts · OCR &amp; Translate · Services)</b></summary>
<br/>
<table>
  <tr>
    <td width="50%" valign="top">
      <a id="msnip-settings-general"></a>
      <b>General</b> · Permissions, appearance and save location<br/><br/>
      <img src="docs/msnip-settings-en.png" width="100%" alt="General settings in light mode, showing Screen Recording and Accessibility permissions above appearance and save location"/>
    </td>
    <td width="50%" valign="top">
      <a id="msnip-settings-shortcuts"></a>
      <b>Shortcuts</b> · Global keys, in-capture keys and presets<br/><br/>
      <img src="docs/msnip-settings-shortcuts-en.png" width="100%" alt="Shortcuts settings in light mode, showing the shortcut preset, Global and In Capture tabs and shortcuts grouped by task"/>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a id="msnip-settings-ocr"></a>
      <b>OCR &amp; Translate</b> · Screenshot display and the floating button<br/><br/>
      <img src="docs/msnip-settings-ocr-en.png" width="100%" alt="OCR &amp; Translate settings in light mode, showing In Place and Side by Side modes and the enabled floating button setting"/>
    </td>
    <td width="50%" valign="top">
      <a id="msnip-settings-services"></a>
      <b>Services</b> · Apple Translation and offline languages<br/><br/>
      <img src="docs/msnip-settings-services-en.png" width="100%" alt="Services settings in light mode, showing Apple Translation in use and the Chinese–English offline model ready"/>
    </td>
  </tr>
</table>
</details>

## Features

MSnip lives in the menu bar and stays out of the Dock, with zero third-party dependencies, 0% idle CPU, and immediate cleanup of full-screen bitmaps and temporary buffers after each session.

- **Context-aware paste for AI terminals**: copy a capture and press `⌘V` in a supported terminal (including IDE terminals) to paste a temporary PNG path for Claude Code or Codex; in chat apps, browsers and Finder, `⌘V` pastes the image or file as expected.
- **Smart snapping & capture modes** (`⌥A` to select, click to lock, double-click to copy):
  - **Smart snapping**: detects the Dock, menu bar, windows, UI controls and visually closed cards while ignoring invisible web / Electron wrapper layers. While the pointer stays inside the highlighted box, it does not jump to a larger box around it. Scroll or press `[` `]` to switch between control, region, window and full screen, or press `F` to align to the window underneath. You can turn snapping off in Settings › General, or press `U` while capturing to turn it off for that capture;
  - **Single window / delayed / full screen**: `⇧↩` exports a window with its native transparent macOS shadow; `⌥W` (1–60 s countdown ring, click to snap immediately) captures context menus and hover states; `⌥S` captures the current display (copy, save or both);
  - **Styling & export**: top-right knobs adjust corner radius and outer glow (`B` / `G`); exports PNG / JPG / HEIC / AVIF / BMP / TIFF with optional 1× Retina downscaling, filename templates (`MSnip-{date}-{time}-{w}x{h}`), and a bottom-right quick preview card on save or recording finish.
- **12 annotation tools & one-click privacy redaction**:
  - Rectangle, ellipse, arrow, line, pen, highlighter, auto-incrementing steps `①②③`, mosaic, Gaussian blur, spotlight, text (plain or capsule) and segment eraser, with handle editing, `⌘C`/`⌘V`, `⌘D` duplicate-in-place and 100-level undo / redo;
  - **Local redaction**: detects API keys / JWTs, emails, phone numbers, 18-digit ID numbers, IPv4 addresses and card numbers on your Mac and masks them in one click (`⌘Z` to undo).
- **Desktop pins, Top Shelf & Collage studio**:
  - **Pins** (`P` / `⌥T`): 8-way resize, glowing border, Live Text selection, `⌘-drag` out as `.png`, `P` click-through, magnetic edge snapping across pins, plus in-place markup, crop and rotation;
  - **Top Shelf** (touch the top screen edge / drag files there / `⌥Q`): holds recent captures, recordings, files and clipboard text notes with click-to-copy, ordered `⌘-click` multi-select and drag-out sharing;
  - **Collage & PDF**: combine images horizontally, vertically or in a 2–4 column grid (aspect presets, spacing, corners, shadow, backdrop, badges, watermark and direct canvas markup), or merge into a multi-page PDF (uniform width, original image size at one PDF point per pixel plus margins and page numbers, A4 or Letter).
- **Scrolling capture & GIF / MP4 recording**:
  - **Scrolling capture** (`⌥F` or `L`): vertical and horizontal stitching in both directions from where you start, with automatic sticky-bar removal, `⌘Z` segment undo and out-of-step self-recovery; the live preview marks which part of the long image is on screen;
  - **Area recording** (`⌥R` or `V`): hardware H.264 MP4 (Standard / HD / Original Retina 1:1, at 30 / 60 fps or display refresh rate) with system audio, click ripples, shortcut badges, **8 live recording annotation tools (pen, highlighter, arrow, rectangle, ellipse, step counter, capsule text and spotlight + 2.6 s laser auto-fade & undo/redo)**, and lossless start/end trimming; GIF in Light / Standard / HD streamed to disk via LZ4 so long clips stay light on RAM.
- **OCR, translation & math to LaTeX** (`⌥E` / `⌥D`):
  - **Selection & text translation** (default `⌥X`): drag to select text or double-click a word in a supported app or webpage, then click the floating button (right-click it to turn it off). You can also press `⌥X` with text selected, or type into the popup when there is no selection. Pick or swap languages, compare services, look up and hear a word, or ask an LLM to polish, correct or explain the text; `⌥↩` pastes the finished translation back;
  - **Translation**: paragraph-level in-place translation (hold mouse to view original, `⇧↩` copies the translated text) and streaming side-by-side view; result windows close after you copy with a button or `⌘↩` (OCR / translation windows stay open when pinned); Apple offline translation on macOS 15+, LLMs over OpenAI Chat / Responses, Anthropic Messages and Gemini protocols (DeepSeek, Zhipu, Qwen, Doubao, Kimi, Ollama and custom relays with primary / fallback failover), plus Tencent, Baidu, Youdao and DeepL; API keys can be stored in the macOS Keychain, and fetched model lists are saved so you can pick a model from a dropdown later;
  - **OCR**: auto (default: small areas are copied silently; large areas, scrolling captures and long results open side by side), silent copy, or side-by-side view. Captures, scrolling captures, pins, Quick Access and the Shelf all follow this setting, and `⌥` switches to the other mode. Very long scrolling captures are recognized in overlapping strips. Engines: Apple offline OCR, vision LLMs, Baidu, Tencent, Youdao or custom HTTP endpoints (Umi-OCR / PaddleOCR / RapidOCR), including table-to-Markdown / TSV and QR / barcode scanning;
  - **Math**: vision LLMs, SimpleTex, Mathpix or basic offline symbol recognition, previewed instantly with offline MathML and typeset with KaTeX when online.

## How it compares

> Compiled from each product's website (late November 2026) at list prices. "—" means not mentioned or unsupported. Please [open an issue](https://github.com/xy-tuoren/MSnip/issues) if anything is out of date.

| | macOS built-in | Shottr | Snipaste | CleanShot X | PixPin | **MSnip** |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Price** | Free | Free to use, $12 license | Free for personal use, Pro from $8.99 | $35 one-time (1 year of updates) | Free basic, membership ¥80/year | **Free for personal and noncommercial use** |
| **Platforms** | macOS | macOS | Windows / macOS / Linux | macOS | Windows / macOS | macOS |
| **Source available** | — | — | — | — | — | **✓** |
| **Pin to desktop** | — | ✓ | ✓ | ✓ | ✓ | **✓** |
| **Scrolling capture** | — | ✓ | — | ✓ vertical + horizontal | ✓ | **✓ vertical + horizontal** |
| **Screen recording** | ✓ video | — | — | ✓ video + GIF | ✓ video + GIF | **✓ MP4 + GIF, MP4 trimming** |
| **Text recognition (OCR)** | after opening in Preview | ✓ | ✓ Pro | ✓ | ✓ | **✓ offline, or a cloud service** |
| **Translate a capture** | after opening in Preview | — | — | — | ✓ membership | **✓ offline, or an LLM** |
| **Math to LaTeX** | — | — | — | — | ✓ membership | **✓ with a recognition service you set up** |
| **Detect and redact sensitive info automatically** | — | — | — | — | ✓ | **✓** |
| **Paste as an image path in terminals** | — | — | — | — | — | **✓** |

- **Which one fits**: macOS built-in or Snipaste is great for basic captures and pins; Bob or Easydict covers selection translation on its own; CleanShot X adds cloud hosting and share links; Snipaste and PixPin cover Windows + Mac; **MSnip fits** when you want captures and pins, selection translation, scrolling capture, recording + trimming, offline OCR & translation, LaTeX, automatic redaction and AI terminal path pasting together in one source-available native app of about 3 MB with no account or telemetry.

## Keyboard shortcuts

Four built-in global presets or custom bindings; Settings › Shortcuts can scan for conflicts with other apps and take priority.

| Action | Left-hand (default) | Number keys | F-keys | Classic |
| :--- | :---: | :---: | :---: | :---: |
| **Capture area** | `⌥A` | `⌃1` | `F1` | `⌃⌘A` |
| **Pin to desktop** | `⌥T` | `⌃2` | `F2` | `⌃⌘T` |
| **Capture current screen** | `⌥S` | `⌃3` | `F3` | `⌃⌘S` |
| **Text translation** | `⌥X` | `⌃4` | `F4` | `⌃⌘X` |
| **Translate screenshot** | `⌥D` | `⌃5` | `F5` | `⌃⌘D` |
| **Extract text (OCR)** | `⌥E` | `⌃6` | `F6` | `⌃⌘E` |
| **Record area (GIF / MP4)** | `⌥R` | `⌃7` | `F7` | `⌃⌘R` |
| **Delayed capture** | `⌥W` | `⌃8` | `F8` | `⌃⌘W` |
| **Scrolling capture** | `⌥F` | `⌃9` | `F9` | `⌃⌘G` |
| **Top Shelf** | `⌥Q` | `⌃0` | `F10` | `⌃⌘K` |
| Math recognition / show-hide pins / recapture last region | Assignable | Assignable | Assignable | Assignable |

<details>
<summary><b>Shortcuts inside the capture overlay and pins</b></summary>

#### Capture overlay (every single key can be changed in Settings)

| Key / gesture | Action |
| :--- | :--- |
| Move / scroll / `[` `]` | Smart snapping; move between control, region, window and full screen |
| `U` | Turn smart snapping off / on for this capture (drag to select while it is off) |
| `Enter` / `C` / double-click | Copy to the clipboard and finish (`⇧⌘C` / `⌥↩` always attach a temporary file path) |
| `S` / `⌘S` (add `⇧` for Save As) | Save to the default folder / open Save As |
| `P` | Pin to desktop |
| `F` / `⇧↩` (add `⌥` for single window) | Align to the window underneath / capture a single window with shadow |
| `B` / `G` (or scroll the top-right knobs) | Corner radius / outer glow (add `⌥` to reset) |
| `1`–`9` / `R` `A` `D` `W` `N` `M` `E` | Rectangle / ellipse, arrow, pen / highlighter, text, steps, mosaic / blur, spotlight, eraser |
| `T` / `⇧T` / `Y` | Extract text (auto picks silent copy or side by side by area size; add `⌥` for the other mode) / math recognition / translate a screenshot (in place by default, add `⌥` to switch to the other view) |
| `L` / `V` | Scrolling capture / record area |
| `Z` / `X` / `I` / `Tab` | Pixel ruler / copy coordinates / color picker / switch color format |

#### Pins

| Key / gesture | Action |
| :--- | :--- |
| Drag any corner or edge | Resize proportionally |
| Scroll / `⌘ + scroll` / `⌥ + scroll` | Zoom / opacity / glow strength |
| Select text / drag empty space / `⌥ + drag` | Select text in the image; dragging snaps to other pins (hold `⌥` to turn snapping off) |
| `⌘ + drag` | Drag the image out as a `.png` file into a chat, browser or Finder |
| `⌘S` / `⇧⌘S` / `↓` on the floating bar | Save to the default folder / Save As |
| `E` / `C` / `R` / `H` / `P` | Annotate / crop / rotate 90° clockwise / flip horizontally / click-through |
| `T` / `Y` / `Esc` | Extract text / translate / close the pin |

</details>

## FAQ

<details>
<summary><strong>macOS says the app is damaged or from an unidentified developer</strong></summary>

The app is not notarized by Apple yet, so macOS quarantines files downloaded in a browser. Run `xattr -cr /Applications/MSnip.app` once and it opens normally. Homebrew installs and builds from source don't hit this.

</details>

<details>
<summary><strong>Do I need to grant Screen Recording and Accessibility again after updating?</strong></summary>

Everyday use and restarts keep your permissions. If you rebuild from source often, run `bash scripts/setup-cert.sh` once to create a persistent local certificate; after that, `bash scripts/install.sh --rebuild` updates never need re-granting.

</details>

<a id="selection-button-help"></a>
<details>
<summary><strong>Why doesn’t the floating translate button appear in some apps or webpages?</strong></summary>

1. Allow MSnip in macOS **System Settings › Privacy & Security › Accessibility**, then turn on **Show floating button on text selection** in **MSnip Settings › OCR & Translate**. [Settings screenshot](docs/msnip-settings-ocr-en.png)
2. Drag across some text or double-click a word, then release the mouse. Try the gesture in TextEdit first, then on a webpage. [TextEdit recording](docs/showcase/selection-translate-en.webp) · [Chrome recording (Chinese UI)](docs/showcase/selection-translate-browser.webp)
3. The button reads the selection through Accessibility and leaves the clipboard alone. Some apps allow copying but don’t expose their selection to Accessibility. With the text still selected, press `⌥X` to let MSnip briefly copy it and restore the clipboard if needed. MSnip skips password fields and password managers. For an image or scanned page, press `⌥D` and select the area to translate.

</details>

<details>
<summary><strong>Does it go online, upload screenshots or collect data?</strong></summary>

It never uploads screenshots or collects data. MSnip has no account and no analytics. Capturing, annotating, redacting, Apple offline OCR, QR scanning, scrolling capture, recording and Apple offline translation all run on your Mac. It only makes network requests in three cases:

- when you configure or explicitly switch to an online/cloud translation service (including the built-in key-free Google Translate), OCR, or math service in Settings › Services and use it, requests go straight to that endpoint;
- when you open the math result window, it downloads a pinned, integrity-checked KaTeX script from jsDelivr to typeset formulas, without uploading anything; offline, it falls back to built-in MathML;
- to check for and install updates: only when you open Settings (or click the version badge at the top left of Settings) does it read the latest public version number from GitHub, sending nothing but the MSnip version — no background polling while idle in the menu bar. When a new version is out, the top-left version badge lights up and "Update to …" appears at the top of the menu; only when you explicitly click Update does it download the matching architecture zip from GitHub Releases, verify its SHA-256 digest and code signature locally, replace the app, and relaunch (Homebrew installs continue to use `brew upgrade --cask msnip`).

To help with troubleshooting, MSnip keeps a local event and error-code log in `~/Library/Logs/MSnip` (no screenshots, recognized or translated text, keys or endpoints; about 1 MB at most). It only leaves your Mac if you click Copy Diagnostics in Settings › General.

</details>

<details>
<summary><strong>I already use Snipaste / PixPin / another screenshot tool. Will they conflict?</strong></summary>

They may want the same shortcuts. Settings › Shortcuts can scan for conflicts and let MSnip take priority, or you can switch to another preset or record your own.

</details>

<details>
<summary><strong>How is it only about 3 MB?</strong></summary>

Many screenshot tools ship an Electron or Qt runtime, a browser engine or `ffmpeg`. MSnip uses only frameworks that come with macOS (AppKit, ScreenCaptureKit, Vision, VideoToolbox, Accelerate, Translation), is compiled for size with unused symbols stripped, and draws its 40 KB palette-optimized icon in code. The packaging script refuses to produce a build over the size limit.

</details>

<details>
<summary><strong>Can I use it commercially? Why not MIT?</strong></summary>

MSnip uses the PolyForm Noncommercial 1.0.0 license: the source is available, and personal, research and noncommercial use is free, but selling it, redistributing it under another name or bundling it into paid products is not allowed. For a commercial license, please [open an issue](https://github.com/xy-tuoren/MSnip/issues).

</details>

<details>
<summary><strong>Automation, architecture &amp; benchmarks (Raycast / URL Scheme / building)</strong></summary>

#### URL Scheme &amp; CLI triggers

Works with Raycast, Alfred, Shortcuts and shell scripts (externally triggered captures always open the interactive overlay for confirmation so other programs cannot silently borrow Screen Recording permission):

```bash
open "msnip://capture"     # also translate, ocr, silent-ocr, shelf, long, record, pin, settings
# Or trigger a running instance: MSnip --enter=ocr|shelf|long|video|pin
```

#### Architecture &amp; build commands

Zero third-party dependencies: algorithms and models live in `MSnipCore` (UI-free, unit-tested) and AppKit UI lives in `MSnip`. CI enforces `≤ 800` lines per file and runs 770+ unit test assertions.

```bash
swift build                          # compile check
swift run MSnipTests                 # run all unit tests
bash scripts/bundle.sh               # package for this Mac's architecture (about 3 MB)
bash scripts/bundle.sh --arch x86_64 # cross-compile the Intel build (≤ 5.0 MB)
```

```text
Sources/
├── MSnipCore/      # geometry and snapping, annotation models, rendering, scroll stitching, GIF / MP4 encoding, OCR and translation config
├── MSnip/          # menu bar, capture overlay, pins, Shelf, collage, recording, OCR / translation windows and settings
└── MSnipTests/     # unit tests with no external framework
scripts/            # bundle.sh / generate-icon.swift / install.sh / notarize.sh / setup-cert.sh / update-cask.sh
```

#### Size and performance

| Item | Value | Notes |
| :--- | :--- | :--- |
| Apple silicon app (arm64) | ~3.2 MB (1.7 MB zipped) | capped at 3.5 MB by the build script |
| Intel app (x86_64) | ~4.5 MB (2.2 MB zipped) | capped at 5.0 MB by the build script |
| App icon | 40 KB | modern PNG icon set generated in code |
| Third-party dependencies / Idle CPU | 0 / 0% | event-driven with zero polling; full-screen bitmaps and temp files are freed immediately |
| Capture overlay refresh | follows display | up to 120 Hz on ProMotion displays |

</details>

## Feedback, Acknowledgments &amp; License

- Found a bug or have an idea? Please [open an issue](https://github.com/xy-tuoren/MSnip/issues) (attaching Settings › General › Copy Diagnostics helps a lot). If MSnip helps you, a ⭐ star helps others find it.
- Thanks to the [LINUX DO](https://linux.do/) community for feedback, suggestions and support, and to the many great native macOS utilities that inspired this project.
- **License**: released under the [PolyForm Noncommercial License 1.0.0](LICENSE) (SPDX: `PolyForm-Noncommercial-1.0.0`, source-available, not an OSI open-source license) — **Allowed**: free personal, research and noncommercial use, building from source, and noncommercial sharing with original notices retained; **Not allowed**: commercial use, selling, rebranded redistribution or integration into paid products/services without written permission; **Commercial licensing**: contact via [GitHub Issues](https://github.com/xy-tuoren/MSnip/issues).

## Star History

<a href="https://www.star-history.com/#xy-tuoren/MSnip&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=xy-tuoren/MSnip&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=xy-tuoren/MSnip&type=Date" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=xy-tuoren/MSnip&type=Date" />
 </picture>
</a>
