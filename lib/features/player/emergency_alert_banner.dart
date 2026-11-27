import 'package:material_ui/material_ui.dart';

import '../../core/models/manifest.dart';

class ParsedEmergencyAlert {
  final String headline;
  final String body;
  final String severity; // 'critical' | 'warning'

  const ParsedEmergencyAlert({
    required this.headline,
    required this.body,
    required this.severity,
  });
}

ParsedEmergencyAlert parseEmergencyOverride(ZoneOverrideSpec ov) {
  final rawUrl = (ov.url ?? '').trim();
  var severity = 'critical';
  var body = '';
  if (rawUrl.startsWith('emergency://')) {
    final uri = Uri.tryParse(rawUrl);
    if (uri != null) {
      if (uri.host.isNotEmpty) {
        severity = uri.host.toLowerCase();
      }
      body = uri.queryParameters['body'] ?? '';
    }
  }
  final headline = ov.name.trim().isNotEmpty ? ov.name.trim() : 'ALLERTA EMERGENZA';
  return ParsedEmergencyAlert(
    headline: headline,
    body: body,
    severity: severity,
  );
}

/// High-visibility offline-capable Priority 1 emergency banner.
class EmergencyAlertBanner extends StatelessWidget {
  final ZoneOverrideSpec alertOverride;

  const EmergencyAlertBanner({super.key, required this.alertOverride});

  @override
  Widget build(BuildContext context) {
    final parsed = parseEmergencyOverride(alertOverride);
    final isWarning = parsed.severity == 'warning';
    final bgColor = isWarning ? const Color(0xFF92400E) : const Color(0xFF991B1B);
    final borderColor = isWarning ? const Color(0xFFFBBF24) : const Color(0xFFF87171);

    return Container(
      width: double.infinity,
      height: double.infinity,
      color: bgColor,
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 920),
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.32),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: 2.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: borderColor.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isWarning ? Icons.warning_amber_rounded : Icons.campaign_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'PRIORITY 1 • AVVISO PRIORITARIO',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Text(
                parsed.headline,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  height: 1.15,
                ),
              ),
              if (parsed.body.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  parsed.body,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
