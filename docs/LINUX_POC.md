# PoC Critico Linux Desktop — Multivideo `media_kit` + WebView Multizona

Riferimento Specifica: Sezione 2.1 e Fase 1 (Settimane 1–2).

## Obiettivo
Validare su Linux Desktop (X11 e Wayland, target Flatpak `com.whysignage.Player`) la riproduzione simultanea di più flussi video decodificati in hardware tramite `media_kit` (`libmpv`) combinata con overlay trasparenti e contenuto WebView con z-ordering deterministico.

## Strategia di Compositing su Linux Desktop
1. **Zone Video (`media_kit` / `libmpv`):**
   - `media_kit_video` renderizza tramite `Texture` Flutter (`VideoController` + OpenGL/Vulkan interop con `libmpv` VA-API/VDPAU/NVDEC), quindi ogni zona video partecipa nativamente al tree `Stack` di Flutter e rispetta `z_index`, clipping, rotazione e alpha blending.
   - Ogni `Player` espone `setVolume(0..100)` indipendente per zona (`zone.audioEnabled ? zone.volume : 0`).
2. **Zone WebView su Linux Desktop:**
   - Su Windows (`WebView2`), macOS/iOS (`WKWebView`) e Android (`AndroidWebView`) il bridge standard `webview_flutter` è maturo.
   - Su Linux Desktop (`webview_flutter` non ha implementazione ufficiale inline):
     - **Strategia Primaria (Offscreen Texture / CEF):** usare `webview_cef` (Chromium Embedded Framework con texture offscreen `Paint` su `Texture` Flutter) così la WebView diventa una texture composita all'interno dello `Stack` di Flutter e può stare sia **sopra** sia **sotto** zone video trasparenti.
     - **Strategia Alternativa (WebKitGTK Child Window):** accettabile solo se la zona Web non è coperta da altri widget Flutter trasparenti (limite noto dei GTK child widgets su X11/Wayland).
   - `lib/features/player/signage_webview.dart` isola il WebView adapter dietro un'interfaccia unica che gestisce anche i widget HTML5 locali (`whysignage-sdk.js`) e l'intercettazione `whysignage://` con allowlist.

## Esecuzione Harness PoC
```bash
flutter run -d linux --dart-define=POC_LINUX=true
```
La schermata `LinuxMultizonePocScreen` fornisce:
- Due `VideoController` `media_kit` simultanei con controllo audio/mute indipendente per zona;
- Un layer Web/Ticker trasparente con selettore interattivo di `z-order` (sopra o sotto i video);
- Telemetria live su frame rate UI (FPS), stato NTP e deriva temporale tra le zone.
