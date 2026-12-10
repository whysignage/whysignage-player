// SPDX-License-Identifier: AGPL-3.0-or-later

/// Canonical running semantic version of WhySignage Player.
/// Release builds inject `--dart-define=WHYSIGNAGE_PLAYER_VERSION=<semver>` from the git tag.
const String kPlayerAppVersion = String.fromEnvironment(
  'WHYSIGNAGE_PLAYER_VERSION',
  defaultValue: '2.31.0',
);
