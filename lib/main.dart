// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'core/triggers/hardware_trigger_watcher.dart';

const bool _pocLinux = bool.fromEnvironment('POC_LINUX', defaultValue: false);
const String _defineProfile = String.fromEnvironment('WHYSIGNAGE_PROFILE', defaultValue: '');
const String _defineOutput = String.fromEnvironment('WHYSIGNAGE_OUTPUT', defaultValue: '');

String _resolveArgOrEnv(List<String> args, String argPrefix, String envKey, String defineVal) {
  for (final arg in args) {
    if (arg.startsWith(argPrefix)) {
      final value = arg.substring(argPrefix.length).trim();
      if (value.isNotEmpty) return value;
    }
  }
  final env = (Platform.environment[envKey] ?? '').trim();
  if (env.isNotEmpty) return env;
  return defineVal.trim();
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final profile = _resolveArgOrEnv(args, '--profile=', 'WHYSIGNAGE_PROFILE', _defineProfile);
  final displayOutput = _resolveArgOrEnv(args, '--output=', 'WHYSIGNAGE_OUTPUT', _defineOutput);
  final initFilePath = _resolveArgOrEnv(args, '--init-file=', 'WHYSIGNAGE_INIT_FILE', '');
  final deeplinkArg = _resolveArgOrEnv(args, '--deeplink=', 'WHYSIGNAGE_DEEPLINK', '');
  final rawUriArg = args.firstWhere(
    (a) => a.trim().startsWith('whysignage://'),
    orElse: () => '',
  ).trim();
  final initialDeeplink = deeplinkArg.isNotEmpty ? deeplinkArg : rawUriArg;
  final audioOnlyEnv = (Platform.environment['WHYSIGNAGE_AUDIO_ONLY'] ?? '').trim().toLowerCase();
  final forceAudioOnly = args.contains('--audio-only') || audioOnlyEnv == 'true' || audioOnlyEnv == '1';
  final hwConfig = parseHardwareTriggerConfig(args: args, env: Platform.environment);
  runApp(
    WhySignageApp(
      startInPoc: _pocLinux,
      forceAudioOnly: forceAudioOnly,
      profileName: profile,
      displayOutput: displayOutput,
      initFilePath: initFilePath,
      initialDeeplink: initialDeeplink,
      gpioPaths: hwConfig.gpioPaths,
      serialPaths: hwConfig.serialPaths,
    ),
  );
}
