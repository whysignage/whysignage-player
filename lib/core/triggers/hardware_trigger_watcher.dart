import 'dart:async';
import 'dart:convert';
import 'dart:io';

class HardwareTriggerConfig {
  final Map<String, String> gpioPaths;
  final List<String> serialPaths;

  const HardwareTriggerConfig({
    this.gpioPaths = const {},
    this.serialPaths = const [],
  });
}

/// Parses `--gpio=<channel>:<path>`, `--serial=<path>`, `WHYSIGNAGE_GPIO`, and `WHYSIGNAGE_SERIAL`.
HardwareTriggerConfig parseHardwareTriggerConfig({
  List<String> args = const [],
  Map<String, String> env = const {},
}) {
  final gpio = <String, String>{};
  final serial = <String>[];

  void addGpioSpec(String rawSpec) {
    final trimmed = rawSpec.trim();
    final colonIdx = trimmed.indexOf(':');
    if (colonIdx <= 0 || colonIdx >= trimmed.length - 1) return;
    final channel = trimmed.substring(0, colonIdx).trim();
    final path = trimmed.substring(colonIdx + 1).trim();
    if (channel.isNotEmpty && path.isNotEmpty) {
      gpio[channel] = path;
    }
  }

  void addSerialPath(String rawPath) {
    final p = rawPath.trim();
    if (p.isNotEmpty && !serial.contains(p)) {
      serial.add(p);
    }
  }

  final envGpio = (env['WHYSIGNAGE_GPIO'] ?? '').trim();
  if (envGpio.isNotEmpty) {
    for (final item in envGpio.split(',')) {
      addGpioSpec(item);
    }
  }
  final envSerial = (env['WHYSIGNAGE_SERIAL'] ?? '').trim();
  if (envSerial.isNotEmpty) {
    for (final item in envSerial.split(',')) {
      addSerialPath(item);
    }
  }

  for (final arg in args) {
    if (arg.startsWith('--gpio=')) {
      addGpioSpec(arg.substring('--gpio='.length));
    } else if (arg.startsWith('--serial=')) {
      addSerialPath(arg.substring('--serial='.length));
    }
  }

  return HardwareTriggerConfig(
    gpioPaths: Map.unmodifiable(gpio),
    serialPaths: List.unmodifiable(serial),
  );
}

class HardwareTriggerEvent {
  final String source; // 'gpio' | 'serial'
  final String channel;
  final String value;
  final DateTime occurredAtUtc;

  const HardwareTriggerEvent({
    required this.source,
    required this.channel,
    required this.value,
    required this.occurredAtUtc,
  });
}

/// Store-Safe watcher for hardware triggers via Linux GPIO sysfs files and newline serial streams.
class HardwareTriggerWatcher {
  final Map<String, String> gpioPaths;
  final Duration pollInterval;
  final void Function(HardwareTriggerEvent event)? onTrigger;

  final Map<String, String> _lastValues = {};
  final StreamController<HardwareTriggerEvent> _controller =
      StreamController<HardwareTriggerEvent>.broadcast();
  final List<StreamSubscription<String>> _serialSubs = [];
  Timer? _timer;

  HardwareTriggerWatcher({
    this.gpioPaths = const {},
    this.pollInterval = const Duration(milliseconds: 200),
    this.onTrigger,
  });

  Stream<HardwareTriggerEvent> get events => _controller.stream;

  void start() {
    if (gpioPaths.isEmpty || _timer != null) return;
    _timer = Timer.periodic(pollInterval, (_) => pollOnce());
  }

  Future<void> pollOnce() async {
    for (final entry in gpioPaths.entries) {
      try {
        final file = File(entry.value);
        if (!await file.exists()) continue;
        final val = (await file.readAsString()).trim();
        final prev = _lastValues[entry.key];
        _lastValues[entry.key] = val;
        if (prev != null && prev != val) {
          _emit(HardwareTriggerEvent(
            source: 'gpio',
            channel: entry.key,
            value: val,
            occurredAtUtc: DateTime.now().toUtc(),
          ));
        }
      } catch (_) {
        // Ignore permission/sandbox read failures cleanly
      }
    }
  }

  void attachSerialStream(Stream<String> lines) {
    _serialSubs.add(lines.listen(
      (line) {
        final ev = parseSerialLine(line);
        if (ev != null) _emit(ev);
      },
      onError: (_) {},
    ));
  }

  Future<bool> watchSerialDevice(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return false;
      final lines = f.openRead().transform(utf8.decoder).transform(const LineSplitter());
      attachSerialStream(lines);
      return true;
    } catch (_) {
      return false;
    }
  }

  static HardwareTriggerEvent? parseSerialLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('GPIO:') && trimmed.contains('=')) {
      final parts = trimmed.substring(5).split('=');
      return HardwareTriggerEvent(
        source: 'serial',
        channel: parts[0].trim(),
        value: parts.sublist(1).join('=').trim(),
        occurredAtUtc: DateTime.now().toUtc(),
      );
    }
    if (trimmed.startsWith('TRIGGER:')) {
      return HardwareTriggerEvent(
        source: 'serial',
        channel: 'serial',
        value: trimmed.substring(8).trim(),
        occurredAtUtc: DateTime.now().toUtc(),
      );
    }
    return HardwareTriggerEvent(
      source: 'serial',
      channel: 'raw',
      value: trimmed,
      occurredAtUtc: DateTime.now().toUtc(),
    );
  }

  void _emit(HardwareTriggerEvent ev) {
    onTrigger?.call(ev);
    if (!_controller.isClosed) {
      _controller.add(ev);
    }
  }

  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    for (final sub in _serialSubs) {
      await sub.cancel();
    }
    _serialSubs.clear();
    await _controller.close();
  }
}
