import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';

const bool _pocLinux = bool.fromEnvironment('POC_LINUX', defaultValue: false);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const WhySignageApp(startInPoc: _pocLinux));
}
