import 'dart:io';

import 'package:flutter/services.dart';

class SystemTelemetrySnapshot {
  final double cpuPercent;
  final int memoryFreeMb;
  final int diskFreeMb;
  final double socTempC;
  final int uptimeSec;

  const SystemTelemetrySnapshot({
    this.cpuPercent = 0.0,
    this.memoryFreeMb = 0,
    this.diskFreeMb = 0,
    this.socTempC = 0.0,
    this.uptimeSec = 0,
  });
}

class ProcStatTicks {
  final int active;
  final int total;

  const ProcStatTicks({required this.active, required this.total});
}

/// Collects native OS hardware telemetry (CPU%, free RAM, free disk, SoC temp, uptime)
/// even when running Store-first without the optional whysignage-helper supervisor daemon.
class SystemTelemetryCollector {
  static const MethodChannel defaultChannel =
      MethodChannel('whysignage/window_control');

  final MethodChannel _channel;
  ProcStatTicks? _prevLinuxTicks;
  bool? _cachedSupportsHevc;

  SystemTelemetryCollector([MethodChannel? channel])
      : _channel = channel ?? defaultChannel;

  Future<bool> detectSupportsHevc() async {
    if (_cachedSupportsHevc != null) return _cachedSupportsHevc!;
    if (Platform.isMacOS || Platform.isIOS) {
      _cachedSupportsHevc = true;
      return true;
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('supportsHevc');
      if (raw is bool) {
        _cachedSupportsHevc = raw;
        return raw;
      }
    } on MissingPluginException {
      // Fall through to ffmpeg probe on desktop Linux/Windows
    } on PlatformException {
      // Fall through
    }
    if (Platform.isLinux || Platform.isWindows) {
      try {
        final res = await Process.run('ffmpeg', ['-hide_banner', '-decoders'])
            .timeout(const Duration(seconds: 2));
        if (res.exitCode == 0) {
          final out = res.stdout.toString().toLowerCase();
          final ok = out.contains('hevc') || out.contains('h265');
          _cachedSupportsHevc = ok;
          return ok;
        }
      } catch (_) {}
    }
    _cachedSupportsHevc = false;
    return false;
  }

  Future<List<Map<String, dynamic>>> detectDisplayOutputs({
    String fallbackPort = 'HDMI-1',
    String fallbackResolution = '',
  }) async {
    try {
      final raw = await _channel.invokeListMethod<Object?>('getDisplayOutputs');
      if (raw != null && raw.isNotEmpty) {
        final list = <Map<String, dynamic>>[];
        for (final item in raw) {
          if (item is Map) {
            list.add(Map<String, dynamic>.from(item));
          }
        }
        if (list.isNotEmpty) return list;
      }
    } on MissingPluginException {
      // Fallback below
    } on PlatformException {
      // Fallback below
    }
    if (fallbackResolution.trim().isNotEmpty) {
      return [
        {
          'output_port': fallbackPort,
          'connected': true,
          'detected_resolution': fallbackResolution.trim(),
        }
      ];
    }
    return const [];
  }

  static ProcStatTicks? parseLinuxProcStatCpu(String content) {
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('cpu ')) continue;
      final parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length < 5) return null;
      final nums = parts.skip(1).map((e) => int.tryParse(e) ?? 0).toList();
      final total = nums.fold<int>(0, (a, b) => a + b);
      final idle = (nums.length > 3 ? nums[3] : 0) + (nums.length > 4 ? nums[4] : 0);
      return ProcStatTicks(active: total - idle, total: total);
    }
    return null;
  }

  static double parseLinuxProcStatDelta(ProcStatTicks? prev, ProcStatTicks? next) {
    if (prev == null || next == null) return 0.0;
    final dt = next.total - prev.total;
    final da = next.active - prev.active;
    if (dt <= 0) return 0.0;
    final pct = (da / dt) * 100.0;
    return (pct.clamp(0.0, 100.0) * 10.0).round() / 10.0;
  }

  static int parseLinuxMemInfoAvailableMb(String content) {
    int? availKb;
    int? freeKb;
    for (final line in content.split('\n')) {
      if (line.startsWith('MemAvailable:')) {
        final m = RegExp(r'(\d+)').firstMatch(line);
        if (m != null) availKb = int.tryParse(m.group(1)!);
      } else if (line.startsWith('MemFree:')) {
        final m = RegExp(r'(\d+)').firstMatch(line);
        if (m != null) freeKb = int.tryParse(m.group(1)!);
      }
    }
    final kb = availKb ?? freeKb ?? 0;
    return kb ~/ 1024;
  }

  Future<SystemTelemetrySnapshot> collect() async {
    if (Platform.isMacOS) {
      try {
        final raw =
            await _channel.invokeMapMethod<Object?, Object?>('getSystemTelemetry');
        if (raw != null) {
          return SystemTelemetrySnapshot(
            cpuPercent: (raw['cpu_percent'] as num?)?.toDouble() ?? 0.0,
            memoryFreeMb: (raw['memory_free_mb'] as num?)?.toInt() ?? 0,
            diskFreeMb: (raw['disk_free_mb'] as num?)?.toInt() ?? 0,
            socTempC: (raw['soc_temp_c'] as num?)?.toDouble() ?? 0.0,
            uptimeSec: (raw['uptime_sec'] as num?)?.toInt() ?? 0,
          );
        }
      } on MissingPluginException {
        // Test or headless environment without native runner
      } on PlatformException {
        // Ignore platform failure
      }
    }

    if (Platform.isLinux) {
      var cpuPct = 0.0;
      var memFreeMb = 0;
      var diskFreeMb = 0;
      var socTempC = 0.0;
      var uptimeSec = 0;
      try {
        final statFile = File('/proc/stat');
        if (await statFile.exists()) {
          final next = parseLinuxProcStatCpu(await statFile.readAsString());
          cpuPct = parseLinuxProcStatDelta(_prevLinuxTicks, next);
          _prevLinuxTicks = next;
        }
      } catch (_) {}
      try {
        final memFile = File('/proc/meminfo');
        if (await memFile.exists()) {
          memFreeMb = parseLinuxMemInfoAvailableMb(await memFile.readAsString());
        }
      } catch (_) {}
      try {
        final thermFile = File('/sys/class/thermal/thermal_zone0/temp');
        if (await thermFile.exists()) {
          final milliC = double.tryParse((await thermFile.readAsString()).trim()) ?? 0.0;
          if (milliC > 1000) socTempC = milliC / 1000.0;
        }
      } catch (_) {}
      try {
        final upFile = File('/proc/uptime');
        if (await upFile.exists()) {
          final first = (await upFile.readAsString()).trim().split(RegExp(r'\s+')).first;
          uptimeSec = double.tryParse(first)?.floor() ?? 0;
        }
      } catch (_) {}
      try {
        final dfRes = await Process.run('df', ['-Pm', '/']).timeout(const Duration(seconds: 2));
        if (dfRes.exitCode == 0) {
          final lines = dfRes.stdout.toString().trim().split('\n');
          if (lines.length >= 2) {
            final cols = lines[1].trim().split(RegExp(r'\s+'));
            if (cols.length >= 4) {
              diskFreeMb = int.tryParse(cols[3]) ?? 0;
            }
          }
        }
      } catch (_) {}
      return SystemTelemetrySnapshot(
        cpuPercent: cpuPct,
        memoryFreeMb: memFreeMb,
        diskFreeMb: diskFreeMb,
        socTempC: socTempC,
        uptimeSec: uptimeSec,
      );
    }

    return const SystemTelemetrySnapshot();
  }
}
