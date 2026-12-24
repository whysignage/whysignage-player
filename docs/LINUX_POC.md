# Linux Desktop — Multivideo `media_kit` + WebKitGTK 4.1 Offscreen WebView Multizona

Riferimento Specifica: Sezione 2.1 e Fase 1 (Settimane 1–2).

## Obiettivo
Validare e supportare su Linux Desktop (X11 e Wayland, target Flatpak `com.whysignage.Player`, `.deb` e AppImage) la riproduzione simultanea di più flussi video decodificati in hardware tramite `media_kit` (`libmpv`) combinata con overlay trasparenti, widget plugin HTML5 firmati e contenuto WebView con z-ordering deterministico.

## Dipendenze di Build Linux
Per compilare il runner GTK 3 + WebKitGTK 4.1 (`flutter build linux` / `flutter run -d linux`) su Debian/Ubuntu 24.04+:

```bash
sudo apt-get update
sudo apt-get install -y \
  clang cmake ninja-build pkg-config \
  libgtk-3-dev libwebkit2gtk-4.1-dev \
  libmpv-dev mpv
```

*(Inoltre è richiesta la libreria FFI Rust PQC compilata con `cargo build --manifest-path native/whysignage_pqc_ffi/Cargo.toml --release` per le build Release).*

## Architettura di Compositing e Isolamento su Linux Desktop
1. **Zone Video (`media_kit` / `libmpv`):**
   - `media_kit_video` renderizza tramite `Texture` Flutter (`VideoController` + OpenGL/Vulkan interop con `libmpv` VA-API/VDPAU/NVDEC), quindi ogni zona video partecipa nativamente al tree `Stack` di Flutter e rispetta `z_index`, clipping, rotazione e alpha blending.
   - Ogni `Player` espone `setVolume(0..100)` indipendente per zona (`zone.audioEnabled ? zone.volume : 0`).
2. **Zone WebView & Client Plugin (`WebKitGTK 4.1` Offscreen Texture):**
   - Implementata nativamente nel runner GTK (`linux/runner/signage_webview_plugin.cc` + `lib/features/player/linux_webview_host.dart`) sopra il canale `whysignage/linux_webview` e `FlPixelBufferTexture`.
   - **Sessioni effimere isolate per vista:** ogni `SignageWebView` istanzia un `WebKitWebsiteDataManager` effimero (`webkit_website_data_manager_new_ephemeral()`) e un `WebKitWebContext` dedicato (nessun dato persistito su disco e nessuna condivisione di cookie/storage/cache tra zone).
   - **Rendering Offscreen affidabile nello Stack Flutter:** la `WebKitWebView` viene realizzata in una `GtkOffscreenWindow` nascosta con compositing software (`WEBKIT_HARDWARE_ACCELERATION_POLICY_NEVER`) e catturata asincronamente tramite `webkit_web_view_get_snapshot()` con conversione Cairo ARGB32 → RGBA non-premoltiplicato su `FlPixelBufferTexture`, garantendo z-order deterministico sia sopra sia sotto zone video e widget trasparenti (inclusi gli screenshot `RepaintBoundary`).
   - **Input puntatore:** click, drag, hover e scroll del widget `Texture` vengono scalati e inoltrati alla `WebKitWebView` offscreen solo quando `interactive: true`.
   - **Sicurezza Zero-Trust (Fail-Closed):**
     - Policy TLS `WEBKIT_TLS_ERRORS_POLICY_FAIL` e rifiuto certificati non validi in `load-failed-with-tls-errors`.
     - Blocco di popup/`window.open`/`target="_blank"`, richieste permessi (`permission-request`), dialoghi JS/auth HTTP, download, menu contestuale e navigazioni cross-origin o fuori dallo scope isolato del plugin.
     - Il bridge JS (`WhySignageBridge` / `WhySignageNative`) e `whysignage-sdk.js` ricevono il token crittografico effimero (`__WHYSIGNAGE_BRIDGE_CAPABILITY__`) **esclusivamente** sui documenti isolati fidati serviti da `LocalHtml5BundleServer` e rispettano le allowlist per zona di `SignageWebView`.

## Esecuzione Build & Harness PoC
```bash
cargo build --manifest-path native/whysignage_pqc_ffi/Cargo.toml --release
flutter pub get
flutter build linux --release

# Oppure avvio interattivo dell'harness multizona:
flutter run -d linux --dart-define=POC_LINUX=true
```
La schermata `LinuxMultizonePocScreen` fornisce:
- Due `VideoController` `media_kit` simultanei con controllo audio/mute indipendente per zona;
- Un layer `SignageWebView` composito come `Texture` con selettore interattivo di `z-order` (sopra o sotto i video);
- Telemetria live su frame rate UI (FPS), stato NTP e deriva temporale tra le zone.
