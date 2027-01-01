import 'dart:async';

/// Watch only while a cached schedule failed verification at startup.
/// Compare wall time with monotonic elapsed time. Neither is used as a
/// substitute for the actual verification time.
class BootClockWatch {
  BootClockWatch({DateTime Function()? now, Duration Function()? elapsed})
      : _now = now ?? DateTime.now,
        _elapsed = elapsed ?? (Stopwatch()..start()).readElapsed {
    _baseline = _now().subtract(_elapsed());
  }

  final DateTime Function() _now;
  final Duration Function() _elapsed;
  late DateTime _baseline;
  Timer? _timer;

  void start(void Function() onCorrection) {
    cancel();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final baseline = _now().subtract(_elapsed());
      if (baseline.difference(_baseline).abs() >= const Duration(seconds: 1)) {
        _baseline = baseline;
        onCorrection();
      }
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

extension on Stopwatch {
  Duration readElapsed() => elapsed;
}
