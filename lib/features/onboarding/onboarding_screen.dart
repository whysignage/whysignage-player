import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/i18n/app_localizations.dart';
import '../../core/models/device_identity.dart';

class OnboardingQrPayload {
  final String serverId;
  final String serverUrl;
  final String relayUrl;
  final String enrollmentToken;

  const OnboardingQrPayload({
    this.serverId = '',
    this.serverUrl = '',
    this.relayUrl = '',
    this.enrollmentToken = '',
  });
}

typedef PairingSubmitCallback = Future<void> Function({
  required String serverId,
  required String serverUrl,
  required String relayUrl,
  required String enrollmentToken,
});

class OnboardingScreen extends StatefulWidget {
  final DeviceIdentity identity;
  final String? confirmationCode;
  final String? errorMessage;
  final bool busy;
  final PairingSubmitCallback onPairSubmit;
  final VoidCallback onPollNow;
  final VoidCallback onOpenLinuxPoc;
  final String localeCode;

  const OnboardingScreen({
    super.key,
    required this.identity,
    this.confirmationCode,
    this.errorMessage,
    this.busy = false,
    required this.onPairSubmit,
    required this.onPollNow,
    required this.onOpenLinuxPoc,
    this.localeCode = 'it',
  });

  static OnboardingQrPayload? parseOnboardingUri(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('{')) {
      try {
        final map = jsonDecode(trimmed) as Map<String, dynamic>;
        return OnboardingQrPayload(
          serverId: (map['server_id'] ?? '') as String,
          serverUrl: (map['server_url'] ?? '') as String,
          relayUrl: (map['relay_url'] ?? '') as String,
          enrollmentToken: (map['token'] ?? map['enrollment_token'] ?? '') as String,
        );
      } catch (_) {
        return null;
      }
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'whysignage' ||
        (uri.host != 'pair' && uri.host != 'enroll')) {
      return null;
    }
    final q = uri.queryParameters;
    return OnboardingQrPayload(
      serverId: q['server_id'] ?? '',
      serverUrl: q['server_url'] ?? '',
      relayUrl: q['relay_url'] ?? '',
      enrollmentToken: q['token'] ?? q['enrollment_token'] ?? '',
    );
  }

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _serverIdCtrl = TextEditingController();
  final _serverUrlCtrl = TextEditingController();
  final _relayUrlCtrl = TextEditingController(text: 'https://relay.whysignage.com');
  final _enrollTokenCtrl = TextEditingController();
  final _qrImportCtrl = TextEditingController();
  bool _showAdvanced = false;

  void _applyOnboardingLink(String raw) {
    final parsed = OnboardingScreen.parseOnboardingUri(raw);
    if (parsed == null) return;
    setState(() {
      if (parsed.serverId.isNotEmpty) _serverIdCtrl.text = parsed.serverId;
      if (parsed.enrollmentToken.isNotEmpty) {
        _enrollTokenCtrl.text = parsed.enrollmentToken;
      }
      if (parsed.serverUrl.isNotEmpty) {
        _serverUrlCtrl.text = parsed.serverUrl;
        _showAdvanced = true;
      }
      if (parsed.relayUrl.isNotEmpty) {
        _relayUrlCtrl.text = parsed.relayUrl;
        _showAdvanced = true;
      }
    });
  }

  @override
  void dispose() {
    _serverIdCtrl.dispose();
    _serverUrlCtrl.dispose();
    _relayUrlCtrl.dispose();
    _enrollTokenCtrl.dispose();
    _qrImportCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations(widget.localeCode);
    final isPending = widget.identity.pairingState == PairingState.pendingApproval;
    final isRevoked = widget.identity.pairingState == PairingState.revoked;

    return Directionality(
      textDirection: l10n.textDirection,
      child: Scaffold(
      backgroundColor: const Color(0xFF020617),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF1E293B)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: const Color(0xFF4F46E5).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF6366F1)),
                          ),
                          child: const Icon(Icons.tv, color: Color(0xFF818CF8)),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'WhySignage Player',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                'Zero-Config Store-First Digital Signage',
                                style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                        ),
                        TextButton.icon(
                          onPressed: widget.onOpenLinuxPoc,
                          icon: const Icon(Icons.layers, size: 16),
                          label: const Text('PoC Multizona'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    if (isRevoked) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF450A0A),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFEF4444)),
                        ),
                        child: const Text(
                          'Dispositivo revocato dall\'amministratore. Esegui un nuovo abbinamento.',
                          style: TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (isPending && widget.confirmationCode != null) ...[
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1B4B),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFF6366F1)),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              'QUARANTENA ZERO-TRUST (PENDING_APPROVAL)',
                              style: TextStyle(
                                color: Color(0xFFA5B4FC),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Inserisci questo codice nella Dashboard per approvare lo schermo:',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 13),
                            ),
                            const SizedBox(height: 12),
                            SelectableText(
                              widget.confirmationCode!,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 34,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 4,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Server ID: ${widget.identity.serverId ?? '-'}',
                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: widget.onPollNow,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Verifica Stato Approvazione'),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: _serverIdCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'Server ID (es. srv-k7x9-m2p4-9a8b)',
                          labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: Color(0xFF020617),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _enrollTokenCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'Enrollment Token QR (Opzionale)',
                          labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: Color(0xFF020617),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _qrImportCtrl,
                        style: const TextStyle(color: Colors.white),
                        onSubmitted: _applyOnboardingLink,
                        decoration: InputDecoration(
                          labelText: 'Link QR Onboarding (whysignage://pair?...)',
                          labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: const Color(0xFF020617),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.qr_code_2),
                            onPressed: () => _applyOnboardingLink(_qrImportCtrl.text),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
                          child: Text(
                            _showAdvanced
                                ? 'Nascondi URL diretto / Relay'
                                : 'Configurazione avanzata (LAN URL / Self-Hosted Relay)',
                          ),
                        ),
                      ),
                      if (_showAdvanced) ...[
                        TextField(
                          controller: _serverUrlCtrl,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            labelText: 'URL Diretto Server (es. http://192.168.1.50:8080)',
                            labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                            filled: true,
                            fillColor: Color(0xFF020617),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _relayUrlCtrl,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            labelText: 'URL Nodo Relay',
                            labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                            filled: true,
                            fillColor: Color(0xFF020617),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (widget.errorMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          widget.errorMessage!,
                          style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: widget.busy
                            ? null
                            : () => widget.onPairSubmit(
                                  serverId: _serverIdCtrl.text,
                                  serverUrl: _serverUrlCtrl.text,
                                  relayUrl: _relayUrlCtrl.text,
                                  enrollmentToken: _enrollTokenCtrl.text,
                                ),
                        icon: const Icon(Icons.link),
                        label: Text(widget.busy ? '...' : l10n.tr('connect')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
