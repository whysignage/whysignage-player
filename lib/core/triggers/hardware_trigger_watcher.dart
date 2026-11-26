import 'dart:async';
import 'dart:io';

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
    _serialSubs.add(lines.listen((line) {
      final ev = parseSerialLine(line);
      if (ev != null) _emit(ev);
    }));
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
