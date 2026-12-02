# Third-Party Licenses & Notices — WhySignage Player

WhySignage Player (`whysignage-player`) incorporates the following open-source Flutter/Dart packages and native multimedia engines. All third-party components remain under their respective licenses.

---

## 1. Dart & Flutter Dependencies (`pubspec.yaml`)

| Package | License | Purpose |
| :--- | :--- | :--- |
| `flutter` | BSD-3-Clause | Cross-platform UI & rendering framework |
| `material_ui` | MIT | Material UI component bindings |
| `cupertino_icons` | MIT | Apple-style icon font |
| `cryptography` | Apache-2.0 | Ed25519 signature verification & X25519 / ChaCha20-Poly1305 |
| `crypto` | BSD-3-Clause | SHA-256 / HMAC hashing |
| `http` | BSD-3-Clause | HTTP client |
| `web_socket_channel` | BSD-3-Clause | Persistent WebSocket client |
| `path_provider` | BSD-3-Clause | Platform cache & storage directories |
| `shared_preferences` | BSD-3-Clause | Persistent device identity & state |
| `path` | BSD-3-Clause | Cross-platform path manipulation |
| `media_kit` | MIT | Cross-platform video playback abstraction |
| `media_kit_video` | MIT | Video texture rendering for Flutter |
| `media_kit_libs_video` | MIT (wrappers) + LGPL/GPL (native libs — see Section 2) | Native `libmpv` / `FFmpeg` runtime libraries |
| `pdfrx` | MIT + Apache-2.0/BSD-3-Clause (`PDFium`) | Offline multi-page PDF renderer powered by PDFium |
| `webview_flutter` | BSD-3-Clause | Sandboxed HTML5 widget & plugin WebView |
| `flutter_svg` | MIT | Vector SVG floorplan & brand rendering |
| `qr` | BSD-3-Clause | Offline QR code generation for Wayfinder PWA handoff |
| `zxing-android-embedded` + `zxing-core` (Android only) | Apache-2.0 | Camera scan of pairing QR codes |
| `flutter_lints` | BSD-3-Clause | Static analysis rules (dev) |

---

## 2. Important Notice on `media_kit` / `libmpv` / `FFmpeg` (Store & Binary Distribution)

`media_kit_libs_video` bundles native **libmpv** and **FFmpeg** binaries. Depending on the target platform and codec build flags, `libmpv` and `FFmpeg` may be licensed under **LGPLv2.1+** or **GPLv2+**:

- **Apple App Store / iOS / macOS / Closed-Store Distribution:** Any official App Store build **must** use **LGPL-only** `FFmpeg` / `libmpv` builds (compiled without `--enable-gpl` / `--enable-version3` GPL-only codecs such as `libx264` or `libx265`) and satisfy LGPLv2.1 relinking/attribution notices, **or** comply with **GNU AGPLv3 / GPLv3** source distribution where permitted by the store platform.
- **Linux (`Flatpak` / `.deb` / `AppImage`) & Windows:** Source code and build scripts for native dependencies must be provided or linked in accordance with **LGPLv2.1+ / GPLv2+ / AGPLv3**.

---

## 3. PDFium (`pdfrx`)

`pdfrx` embeds Google **PDFium** (`BSD-3-Clause` / `Apache-2.0`), which is fully compatible with **GNU AGPLv3** and App Store distribution.
