/// Detects rapid HID barcode / RFID wedge bursts while ignoring slow manual typing.
class LocalTriggerListener {
  final int maxInterKeyMs;
  final int minLength;
  final void Function(String code) onScan;

  final StringBuffer _buffer = StringBuffer();
  DateTime? _lastKeyAt;

  LocalTriggerListener({
    this.maxInterKeyMs = 60,
    this.minLength = 4,
    required this.onScan,
  });

  String get currentBuffer => _buffer.toString();

  /// Feeds a single character or terminator ('\n' / '\r') with an optional clock for testing.
  void handleKey({
    String? character,
    bool isEnter = false,
    DateTime? timestamp,
  }) {
    final now = timestamp ?? DateTime.now();

    if (_lastKeyAt != null &&
        now.difference(_lastKeyAt!).inMilliseconds > maxInterKeyMs) {
      _buffer.clear();
    }
    _lastKeyAt = now;

    if (isEnter || character == '\n' || character == '\r') {
      final scanned = _buffer.toString().trim();
      _buffer.clear();
      _lastKeyAt = null;
      if (scanned.length >= minLength) {
        onScan(scanned);
      }
      return;
    }

    if (character != null && character.isNotEmpty) {
      _buffer.write(character);
    }
  }

  void reset() {
    _buffer.clear();
    _lastKeyAt = null;
  }
}
