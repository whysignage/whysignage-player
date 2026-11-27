import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/i18n/app_localizations.dart';
import '../../core/models/device_identity.dart';
import '../../core/ui/brand_logo.dart';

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
  final String? statusMessage;
  final bool busy;
  final PairingSubmitCallback onPairSubmit;
  final VoidCallback onPollNow;
  final VoidCallback? onCancelPairing;
  final VoidCallback onOpenLinuxPoc;
  final String localeCode;
  final String profileName;

  const OnboardingScreen({
    super.key,
    required this.identity,
    this.confirmationCode,
    this.errorMessage,
    this.statusMessage,
    this.busy = false,
    required this.onPairSubmit,
    required this.onPollNow,
    this.onCancelPairing,
    required this.onOpenLinuxPoc,
    this.localeCode = 'it',
    this.profileName = '',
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
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _serverIdCtrl.text = widget.identity.serverId ?? '';
    _serverUrlCtrl.text = widget.identity.serverUrl ?? '';
    if ((widget.identity.relayUrl ?? '').isNotEmpty) {
      _relayUrlCtrl.text = widget.identity.relayUrl!;
    }
    if (_serverUrlCtrl.text.trim().isNotEmpty) {
      _showAdvanced = true;
    }
  }

  void _applyOnboardingLink(String raw) {
    final parsed = OnboardingScreen.parseOnboardingUri(raw);
    if (parsed == null) return;
    setState(() {
      _validationError = null;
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

  bool _isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  void _submitPairing() {
    final qrRaw = _qrImportCtrl.text.trim();
    if (qrRaw.isNotEmpty) {
      final parsed = OnboardingScreen.parseOnboardingUri(qrRaw);
      if (parsed == null) {
        setState(() {
          _validationError =
              'Link QR Onboarding non valido (atteso whysignage://pair?server_id=...).';
        });
        return;
      }
      _applyOnboardingLink(qrRaw);
    }

    final serverId = _serverIdCtrl.text.trim();
    final serverUrl = _serverUrlCtrl.text.trim();
    final relayUrl = _relayUrlCtrl.text.trim();

    if (serverId.isEmpty) {
      setState(() {
        _validationError =
            'Inserisci il Server ID (obbligatorio quando non usi un QR code, es. srv-xxxx-xxxx-xxxx).';
      });
      return;
    }
    if (serverUrl.isNotEmpty && !_isValidHttpUrl(serverUrl)) {
      setState(() {
        _validationError =
            'URL Diretto Server non valido: usa il formato http://... o https://...';
      });
      return;
    }
    if (relayUrl.isNotEmpty && !_isValidHttpUrl(relayUrl)) {
      setState(() {
        _validationError =
            'URL Nodo Relay non valido: usa il formato http://... o https://...';
      });
      return;
    }

    setState(() => _validationError = null);
    widget.onPairSubmit(
      serverId: serverId,
      serverUrl: serverUrl,
      relayUrl: relayUrl,
      enrollmentToken: _enrollTokenCtrl.text.trim(),
    );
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
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Container(
                padding: const EdgeInsets.all(20),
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
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF1E293B)),
                          ),
                          child: const WhySignageBrandLogo(
                            variant: BrandLogoVariant.icon,
                            width: 48,
                            height: 48,
                            borderRadius: 11,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.profileName.trim().isEmpty
                                    ? 'WhySignage Player'
                                    : 'WhySignage Player • ${widget.profileName.trim()}',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              const Text(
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
                    const SizedBox(height: 14),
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
                            if ((widget.identity.serverUrl ?? '').isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Indirizzo LAN rilevato: ${widget.identity.serverUrl}',
                                style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 12),
                              ),
                            ],
                            const SizedBox(height: 8),
                            const Text(
                              'Se lo schermo non compare nella Dashboard, verifica che la finestra di abbinamento (Dispositivi → Apri 15 min) sia aperta e premi Annulla / Riprova.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: widget.onPollNow,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Verifica Stato Approvazione'),
                                ),
                                if (widget.onCancelPairing != null)
                                  OutlinedButton.icon(
                                    onPressed: widget.onCancelPairing,
                                    icon: const Icon(Icons.undo, size: 18),
                                    label: const Text('Annulla / Riprova abbinamento'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: _serverIdCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'Server ID * (obbligatorio senza QR, es. srv-k7x9-m2p4-9a8b)',
                          labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: Color(0xFF020617),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Senza URL diretto, il player cerca automaticamente il server sulla rete locale tramite questo Server ID.',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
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
                      if (widget.busy && (widget.statusMessage ?? '').isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF3B82F6)),
                          ),
                          child: Row(
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  widget.statusMessage!,
                                  style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if ((_validationError ?? widget.errorMessage) != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF450A0A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFEF4444)),
                          ),
                          child: Text(
                            _validationError ?? widget.errorMessage!,
                            style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: widget.busy ? null : _submitPairing,
                        icon: const Icon(Icons.link),
                        label: Text(widget.busy ? '...' : l10n.tr('connect')),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Prima di abbinare, apri la finestra nella Dashboard (Dispositivi → Apri 15 min).',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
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
