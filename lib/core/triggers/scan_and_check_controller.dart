import 'dart:async';

import 'local_trigger_listener.dart';

class ScanCatalogItem {
  final String barcode;
  final String sku;
  final String name;
  final int priceCents;
  final int promoPriceCents;
  final int stockQty;

  const ScanCatalogItem({
    required this.barcode,
    this.sku = '',
    required this.name,
    required this.priceCents,
    this.promoPriceCents = 0,
    this.stockQty = 0,
  });
}

class ScanLookupResult {
  final String barcode;
  final ScanCatalogItem? item;
  final int latencyUs;

  const ScanLookupResult({
    required this.barcode,
    required this.item,
    required this.latencyUs,
  });

  bool get found => item != null;
}

/// High-speed O(1) barcode / NFC price checker controller wrapping LocalTriggerListener
/// with configurable idle auto-return timer.
class ScanAndCheckController {
  final int displayTimeoutSec;
  final void Function(ScanLookupResult result)? onLookup;
  final void Function()? onIdleTimeout;

  final Map<String, ScanCatalogItem> _catalog = <String, ScanCatalogItem>{};
  late final LocalTriggerListener _listener;
  Timer? _idleTimer;
  ScanLookupResult? _activeResult;

  ScanAndCheckController({
    this.displayTimeoutSec = 12,
    this.onLookup,
    this.onIdleTimeout,
    int maxInterKeyMs = 60,
  }) {
    _listener = LocalTriggerListener(
      maxInterKeyMs: maxInterKeyMs,
      minLength: 4,
      onScan: (code) => lookupCode(code),
    );
  }

  int get catalogSize => _catalog.length;
  ScanLookupResult? get activeResult => _activeResult;

  void loadCatalog(Iterable<ScanCatalogItem> items) {
    _catalog.clear();
    for (final item in items) {
      final key = item.barcode.trim();
      if (key.isNotEmpty) {
        _catalog[key] = item;
      }
    }
  }

  ScanLookupResult lookupCode(String rawCode) {
    final sw = Stopwatch()..start();
    final clean = rawCode.trim();
    final hit = _catalog[clean];
    sw.stop();

    final res = ScanLookupResult(
      barcode: clean,
      item: hit,
      latencyUs: sw.elapsedMicroseconds,
    );
    _activeResult = res;
    _idleTimer?.cancel();
    _idleTimer = Timer(Duration(seconds: displayTimeoutSec), () {
      _activeResult = null;
      onIdleTimeout?.call();
    });
    onLookup?.call(res);
    return res;
  }

  void handleKey({
    String? character,
    bool isEnter = false,
    DateTime? timestamp,
  }) {
    _listener.handleKey(
      character: character,
      isEnter: isEnter,
      timestamp: timestamp,
    );
  }

  void dispose() {
    _idleTimer?.cancel();
  }
}
