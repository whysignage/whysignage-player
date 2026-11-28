import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'core/triggers/hardware_trigger_watcher.dart';

const bool _pocLinux = bool.fromEnvironment('POC_LINUX', defaultValue: false);
const String _defineProfile = String.fromEnvironment('WHYSIGNAGE_PROFILE', defaultValue: '');

String _resolveProfile(List<String> args) {
  for (final arg in args) {
    if (arg.startsWith('--profile=')) {
      final value = arg.substring('--profile='.length).trim();
      if (value.isNotEmpty) return value;
    }
  }
  final env = (Platform.environment['WHYSIGNAGE_PROFILE'] ?? '').trim();
  if (env.isNotEmpty) return env;
  return _defineProfile.trim();
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final profile = _resolveProfile(args);
  final hwConfig = parseHardwareTriggerConfig(args: args, env: Platform.environment);
  runApp(
    WhySignageApp(
      startInPoc: _pocLinux,
      profileName: profile,
      gpioPaths: hwConfig.gpioPaths,
      serialPaths: hwConfig.serialPaths,
    ),
  );
}
