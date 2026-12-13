# Guida al Rilascio sugli Store Ufficiali

WhySignage Player è progettato per la distribuzione **Store-First** (nessun download di codice binario eseguibile a runtime; tutti i plugin client usano HTML5/JS sandboxato con `whysignage-sdk.js`).

## Target Ufficiali
1. **Apple App Store (iOS & macOS):** Bundle ID `com.whysignage.player`, Privacy Manifest incluso in `ios/Runner/PrivacyInfo.xcprivacy` e `macos/Runner/PrivacyInfo.xcprivacy`, schema URL `whysignage://` configurato.
2. **Google Play Store & AOSP APK:** Application ID `com.whysignage.player`, metadata in `packaging/stores/google-play/metadata.json`.
3. **Microsoft Store (Windows):** Identity `com.whysignage.player`, configurazione MSIX in `packaging/stores/msix/msix_config.yaml`.
4. **Flathub & AppImage (Linux Desktop):** App ID `com.whysignage.Player`, manifest Flatpak in `packaging/flatpak/com.whysignage.Player.yml` e script AppImage in `packaging/appimage/build-appimage.sh`.

## Trigger Release Automatica
Tagga una versione semantica (`git tag v0.2.0 && git push origin v0.2.0`) per avviare `.github/workflows/release.yml`.

Per il rilascio Android e il recupero dei dispositivi esistenti, vedi [Android release signing](ANDROID_SIGNING_CONTINUITY.md).
