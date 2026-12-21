# Changelog

All notable changes to **文鳐 (Wenyao)** are documented in this file.

## [0.1.0-alpha1] - 2026-12-21

First public alpha release across **Windows x64 (Portable & Installer)** and **Linux x64 (Debian/Ubuntu `.deb` & `AppImage`)**.

### Highlights
- **Branding & Icon**: Officially named **文鳐 (Wenyao)** with custom alpha-transparent squircle icon across Windows `.ico`, Linux `hicolor` PNGs, installer banners, window title bars, and in-app navigation.
- **Dictionary Mode**: Pure LLM-driven academic dictionary strictly adhering to Rule A1 (foreign words with IPA/kana/phonetics) and Rule A2 (Chinese words with English phonetics, Japanese Romaji, or IPA, usage scenarios, and example sentences).
- **Text Translation Mode**: Streaming academic translation with automatic source-language detection (plus pluggable detector slot), unrestricted target language picker, custom glossaries, and Deep Thinking toggle.
- **Document Translation Mode**:
  - Multi-format import: **PDF**, **DOCX**, **Markdown**, **LaTeX/TeX**, and **TXT**;
  - Three PDF parsing pipelines: **Local Text** (free, simple layouts), **Vision LLM (VLM)**, and **Dedicated OCR** (Mistral OCR / MinerU OCR / OpenAI-compatible VLM/OCR);
  - Strict formula/code protection, running header/rubric stripping (`Article` / `Letter` etc.), non-first-page heading level normalization (H2 max), isolated figure/table caption extraction (including Nature `Fig. N | ...`), and cross-page paragraph merging;
  - Synchronized original-PDF side-by-side reader with 1:2 scrollable caption/body panes, auto-collapsed preflight summary, full-viewport preview, clean new-task vs active-task separation, stale task refresh guards, and close-task flow;
  - Coherent **Markdown (`.md`)** and **Typst + MiTeX PDF (`.pdf`)** export with continuous prose, consolidated split bibliographies (e.g., Nature Methods references), and all figure/table captions organized cleanly at the end;
  - Resilient overflow recovery: `max_tokens`/thinking-aware chunk budgeting, caption/prose bisection, dynamic context trimming, and per-slice standard-mode fallback on reasoning truncation.
- **Providers & Settings**:
  - Multi-provider configuration with secure OS credential storage (Windows Credential Manager & Linux Secret Service);
  - Automatic detection of provider-reported model context windows and max output tokens during model discovery, defaulting to `256,000` tokens with manual override when omitted by the provider.
- **Packaging & CI**:
  - Windows x64 Portable ZIP & Inno Setup 6 Installer (`Wenyao-0.1.0-alpha1-win64-portable.zip`, `Wenyao-0.1.0-alpha1-win64-setup.exe`);
  - Debian/Ubuntu `.deb` & Linux `x86_64` AppImage (`wenyao_0.1.0-alpha1_amd64.deb`, `Wenyao-0.1.0-alpha1-x86_64.AppImage`);
  - Automated cross-platform CI and tag-driven GitHub Releases workflow.
