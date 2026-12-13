# Android release signing and existing devices

Keep the production application ID `com.whysignage.player`. Do not remove an
existing installation, clear its storage, or distribute a differently signed APK
as an update.

## Recoverability and installed cohorts

The GitHub v2.32.0 APK carries the Android Debug certificate with SHA-256
`1daa4e3224b116678328a68793919a435d703d9c694135d04d75cc646617ebba`.
The historical workflow used the default debug signer on a GitHub-hosted
`ubuntu-latest` job. No key injection, key cache, or key upload was configured;
only the signed APK and AAB were uploaded. The signed files contain a public
certificate, not the private signing key. Rerunning the workflow creates a fresh
runner and cannot recover that key. The only remaining recovery path is a
separately preserved, owner-managed copy whose public fingerprint matches.
Check only known signing backups and documented aliases. Do not copy a signing
key into a support exchange.

Do not assume all installed devices use the GitHub fingerprint: development
builds and store builds can differ. Inventory app version, distribution source,
and public signing certificate on a representative device from each cohort.
Read the certificate of an approved APK with
`apksigner verify --print-certs /path/to/approved.apk`. For Google Play use
**App integrity → App signing key certificate**, not the upload certificate.
Android accepts an in-place update only under the matching signing identity or
a supported, valid signing lineage; signing rotation cannot be fabricated
without the old authority. Registering a new Play signing key does not fix a
different signature on an already-installed sideloaded APK.

## Permanent signing

1. Decide and document the intended channels before creating the durable key.
   Play-only: use Play App Signing with a distinct, resettable upload key.
   Play plus direct downloads that can update one another: enroll the same
   owner-controlled app signing identity in Play and use it for direct APKs.
   Distinguish the AAB upload certificate from the APK distribution certificate.
2. Keep signer custody under authorized maintainers with restricted access and
   encrypted separate backups. Record public fingerprints, owners, date, and
   recovery process. Rehearse restore and compare public fingerprints without
   committing or transmitting private material. Prefer a dedicated managed
   signing service or protected release environment; approve production signing
   separately from ordinary CI.
3. Direct downloads use the owner-side `scripts/release_android_locally.sh`.
   Never upload the Android private key to GitHub. Set `ANDROID_HOME` and
   `WHYSIGNAGE_ANDROID_KEY_ALIAS`; obtain `WHYSIGNAGE_ANDROID_STORE_PASSWORD`
   and `WHYSIGNAGE_ANDROID_KEY_PASSWORD` through the local password manager or a
   silent terminal prompt (no shell history or shared logs). Run the script
   in a clean, trusted checkout at the reviewed version tag, with a keystore
   readable only by the owner (mode 0400 or 0600) and a new output directory
   outside the checkout. It sends passwords only to local signing-tool
   subprocesses, not to the app build. Pin the approved public certificate in
   `packaging/stores/google-play/direct-release-cert.sha256`. Only the verified
   APK and its checksum are candidates for distribution. The script does not
   upload either artifact. v2.32.2 remains desktop-only; use a later reviewed
   tag with version code greater than 34. Local build prerequisites are Flutter
   3.50.1, Java/keytool, Android SDK Build Tools 36.0.0, the pinned Android NDK,
   and Rust target support for `aarch64-linux-android`,
   `armv7-linux-androideabi`, and `x86_64-linux-android`.
4. Gate each release on an increasing version code, exact app ID, expected
   certificate, and an in-place install over a retained previous **production**
   APK on device(s), preserving the paired identity and playback. Compare
   Store-generated APKs with the Play certificate and sideloaded APKs with their
   separately documented certificate. If rollout is a new installation-only
   signing baseline, label it accordingly and do not advertise it as an OTA
   update for a legacy cohort.

## Preserve installations without the historic key

Until a safe cutover has been tested, leave the current player installed. Keep
the display running or offer a separately configured Web Player or spare device
if its capabilities fit. In Core, inventory the existing display and its group,
location, template/layout, schedules and per-device overrides, zones/outputs,
video-wall membership/plugin bindings, and offline behavior. Record those
settings securely at the server; do not export tokens, Android Keystore keys,
or raw player storage.

Pair a staged replacement using authorized enrollment, giving it a fresh
device identity. Restore/transfer assignments in Core, verify signed playlist,
outputs, live media, schedules, and offline restart. If a repeatable migration is
needed, build an audited Core-side administrative replacement: authorize both
devices within the same tenant, copy bindings transactionally, make rollback
possible before revoking the old identity, and retain an audit event. Do not
copy private identity keys between installs or assume there is already a
one-click transfer. Approve a cutover only after an operator confirms parity and
the replacement is serving. Retire/revoke the old identity after cutover, not
before. A legacy same-device install with no old signing key remains blocked
for seamless in-place update; changing the package ID or removal is not part
of this plan.

References: [Android signing](https://developer.android.com/studio/publish/app-signing),
[Android update requirements](https://developer.android.com/google/play/app-updates),
[GitHub-hosted runner isolation](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).
