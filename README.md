<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/whysignage-logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="brand/whysignage-logo-light.svg">
    <img alt="WhySignage Logo" src="brand/whysignage-logo-light.svg" width="420">
  </picture>
</p>

<h3 align="center">Open-Source Multi-Zone Digital Signage Player for Linux, Windows, macOS, Android, Android TV / Fire TV &amp; iOS</h3>

<p align="center">
  <a href="https://github.com/whysignage/whysignage-player/actions/workflows/ci.yml"><img src="https://github.com/whysignage/whysignage-player/actions/workflows/ci.yml/badge.svg" alt="CI Status"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3%20%2B%20Commercial-blue.svg" alt="License: AGPLv3 + Commercial"></a>
  <a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-Stable-02569B.svg" alt="Flutter Stable"></a>
  <a href="./CHANGELOG.md"><img src="https://img.shields.io/badge/Release-v2.30.0-emerald.svg" alt="Release v2.30.0"></a>
</p>

---

**WhySignage Player** (`whysignage-player`) is the offline-first, Store-Safe, multi-zone Flutter client for **[WhySignage](https://github.com/whysignage/whysignage-core)**.

- **App Store / Play Store / Microsoft Store ID:** `com.whysignage.player`
- **Flatpak ID (Linux Desktop):** `com.whysignage.Player`
- **Deeplink URI Scheme:** `whysignage://`

> Running a fleet and don't want to self-host the server? Connect your players to **[WhySignage Cloud](https://cloud.whysignage.com)**.

---

## Key Features

| Area | Highlights |
| :--- | :--- |
| **Zero-Config, PQC v2 & QR Pairing** | Connect via `Server ID` over E2E Relay (`X25519` + `ChaCha20-Poly1305`) or direct LAN URL, **Hybrid Post-Quantum Cryptography v2 (`Ed25519 + ML-DSA-65` FIPS 204 via native Rust FFI `native/whysignage_pqc_ffi`)**, compact Pairing QR v2 with anti-downgrade ratchet, native camera QR scanner (Android/iOS/macOS), cold-start deeplink buffering, SAS confirmation & optional `edgeCacheUrl` |
| **Offline-First, SHA-384 & Demo Mode** | Verified dual **SHA-256 + SHA-384** CAS Pre-Playback Integrity Gate with automatic quarantine and `TAMPER_DETECTED` security alerts, plus built-in **Offline Demo Mode** for instant zero-server kiosk previews |
| **In-Store Radio & Background Audio** | Dedicated ambient audio engine supporting **Radio Granellìk** (`main-free` + Pro channels + Track-by-Track Smart Feed), spot-break `ducking` / `pause` / `icy_boundary_timeshift` policies & `audio.track_changed` Now Playing widget events |
| **Smart TV & D-Pad Support** | Native **Android TV / Amazon Fire TV** leanback D-Pad navigation and hardware decoder / codec capability reporting to Core |
| **Multi-Zone & Videowall Engine** | `media_kit`/`libmpv` video, images/SVG, `pdfrx` PDF, sandboxed WebView with `whysignage://` allowlist, deterministic NTP/Epoch sync & `VideowallTileView` bezel compensation |
| **Wayfinder & QR PWA Handoff** | Multi-floor client-side A\* navigation with PMR accessible routing and offline QR handoff to smartphone |
| **Local HID Triggers & Edge AI** | `LocalTriggerListener` for barcode/RFID readers and GDPR-safe `EdgePluginRegistry` / `LocalVoiceIntentRouter` (no biometric PII) |
| **14 Locales with RTL** | Full UI localization (`en`, `it`, `ar`, `he`, `es`, `fr`, `de`, `pt-PT`, `pt-BR`, `pl`, `ru`, `zh`, `hi`, `ja`) |

---

## Quick Start (Development & Testing)

```bash
# Linux desktop build prerequisites (Debian / Ubuntu 24.04+):
# sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev libwebkit2gtk-4.1-dev libmpv-dev mpv

# 1. Build & test the native Rust Hybrid PQC v2 FFI library (requires Rust toolchain)
cd native/whysignage_pqc_ffi && cargo test && cargo build --release && cd ../..

# 2. Fetch Flutter dependencies & run static analysis + test suite
git clone https://github.com/whysignage/whysignage-player.git
cd whysignage-player
flutter pub get
flutter analyze
flutter test

# Build or launch on Linux Desktop (WebKitGTK 4.1 offscreen texture WebView + media_kit):
flutter build linux --release
flutter run -d linux --dart-define=POC_LINUX=true
```

---

## Ecosystem & Licensing

- **Control Plane & Server:** [`whysignage/whysignage-core`](https://github.com/whysignage/whysignage-core) (AGPLv3 + Commercial)
- **Smart TV & Browser Web Player:** [`whysignage/whysignage-web-player`](https://github.com/whysignage/whysignage-web-player) (AGPLv3 + Commercial — Samsung Tizen, LG webOS & PWA)
- **Plugin SDK & Official Plugins:** [`whysignage/whysignage-sdk`](https://github.com/whysignage/whysignage-sdk) (MIT — includes Radio Granellìk In-Store)
- **Licensing:** GNU **AGPLv3** ([`LICENSE`](./LICENSE)) + Commercial Dual License ([`COMMERCIAL-LICENSE.md`](./COMMERCIAL-LICENSE.md)). See [`THIRD_PARTY_LICENSES.md`](./THIRD_PARTY_LICENSES.md) for `libmpv`/`FFmpeg`/`PDFium` notices.
- **Trademark:** WhySignage name, WhySignage logo, and `com.whysignage.*` identifiers are protected by [`TRADEMARK.md`](./TRADEMARK.md).
- **Security & Contributing:** [`SECURITY.md`](./SECURITY.md) | [`CONTRIBUTING.md`](./CONTRIBUTING.md)
