import 'dart:async';
import 'tv_boot_permission.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/app_localizations.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/manifest.dart';
import '../../core/ui/brand_logo.dart';
import '../../core/ui/tv_focus_wrapper.dart';
import '../player/multizone_stage.dart' show parseAccentColorHex;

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
  final VoidCallback? onStartOfflineDemo;
  final String localeCode;
  final ValueChanged<String>? onLocaleChanged;
  final String profileName;
  final FallbackSpec? branding;
  final bool showPocButton;
  final bool isTvMode;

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
    this.onStartOfflineDemo,
    this.localeCode = 'it',
    this.onLocaleChanged,
    this.profileName = '',
    this.branding,
    this.showPocButton = false,
    this.isTvMode = false,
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
  late String _selectedLocale;

  @override
  void initState() {
    super.initState();
    _selectedLocale = widget.localeCode;
    _serverIdCtrl.text = widget.identity.serverId ?? '';
    _serverUrlCtrl.text = widget.identity.serverUrl ?? '';
    if ((widget.identity.relayUrl ?? '').isNotEmpty) {
      _relayUrlCtrl.text = widget.identity.relayUrl!;
    }
    if (_serverUrlCtrl.text.trim().isNotEmpty) {
      _showAdvanced = true;
    }
  }

  @override
  void didUpdateWidget(covariant OnboardingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localeCode != widget.localeCode &&
        _selectedLocale != widget.localeCode) {
      _selectedLocale = widget.localeCode;
    }
  }

  void _applyOnboardingLink(String raw) {
    final parsed = OnboardingScreen.parseOnboardingUri(raw);
    if (parsed == null) {
      final l10n = AppLocalizations(_selectedLocale);
      setState(() => _validationError = l10n.tr('err_invalid_qr'));
      return;
    }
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

  /// Opens the native camera scanner (Android, iOS, macOS). Where there is no
  /// scanner or no usable camera, falls back to a link copied to the clipboard.
  Future<void> _scanQrCodeOrClipboard() async {
    const channel = MethodChannel('com.whysignage.player/qr');
    String? raw;
    try {
      raw = await channel.invokeMethod<String>('scanQr');
      // The scanner ran and the user closed it: leave the form untouched.
      if (raw == null) return;
    } on MissingPluginException {
      raw = null;
    } on PlatformException {
      raw = null;
    }
    if (raw == null || raw.trim().isEmpty) {
      try {
        final clip = await Clipboard.getData('text/plain');
        raw = clip?.text;
      } catch (_) {}
    }
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    _qrImportCtrl.text = raw.trim();
    _applyOnboardingLink(raw.trim());
  }

  bool _isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  void _submitPairing() {
    final l10n = AppLocalizations(_selectedLocale);
    final qrRaw = _qrImportCtrl.text.trim();
    if (qrRaw.isNotEmpty) {
      final parsed = OnboardingScreen.parseOnboardingUri(qrRaw);
      if (parsed == null) {
        setState(() {
          _validationError = l10n.tr('err_invalid_qr');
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
        _validationError = l10n.tr('err_missing_server_id');
      });
      return;
    }
    if (serverUrl.isNotEmpty && !_isValidHttpUrl(serverUrl)) {
      setState(() {
        _validationError = l10n.tr('err_invalid_server_url');
      });
      return;
    }
    if (relayUrl.isNotEmpty && !_isValidHttpUrl(relayUrl)) {
      setState(() {
        _validationError = l10n.tr('err_invalid_relay_url');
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
    final l10n = AppLocalizations(_selectedLocale);
    final isPending = widget.identity.pairingState == PairingState.pendingApproval;
    final isRevoked = widget.identity.pairingState == PairingState.revoked;

    return Directionality(
      textDirection: l10n.textDirection,
      child: Scaffold(
      backgroundColor: const Color(0xFF020617),
      body: SafeArea(
        child: TvFocusableScope(
          applyOverscanSafeArea: widget.isTvMode,
          onBack: isPending ? widget.onCancelPairing : null,
          child: Center(
            child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF1E293B)),
                          ),
                          child: WhySignageBrandLogo(
                            variant: BrandLogoVariant.icon,
                            width: 44,
                            height: 44,
                            borderRadius: 11,
                            customLogoUrl: widget.branding?.logoUrl,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.profileName.trim().isEmpty
                                    ? (widget.branding?.label.trim().isNotEmpty == true
                                        ? widget.branding!.label.trim()
                                        : l10n.tr('app_title'))
                                    : '${widget.branding?.label.trim().isNotEmpty == true ? widget.branding!.label.trim() : l10n.tr('app_title')} • ${widget.profileName.trim()}',
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                widget.branding?.subtitle.trim().isNotEmpty == true
                                    ? widget.branding!.subtitle.trim()
                                    : l10n.tr('subtitle'),
                                style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                        ),
                        if (kDebugMode || widget.showPocButton)
                          TextButton.icon(
                            onPressed: widget.onOpenLinuxPoc,
                            icon: const Icon(Icons.layers, size: 16),
                            label: Text(l10n.tr('poc_button')),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 3,
                      runSpacing: 3,
                      children: [
                        for (final code in AppLocalizations.supportedLocales)
                          ChoiceChip(
                            key: ValueKey('onboarding-locale-$code'),
                            label: Text(
                              code.toUpperCase(),
                              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600),
                            ),
                            labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                            padding: EdgeInsets.zero,
                            visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            selected: _selectedLocale == code,
                            onSelected: (_) {
                              setState(() {
                                _selectedLocale = code;
                                _validationError = null;
                              });
                              widget.onLocaleChanged?.call(code);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (isRevoked) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF450A0A),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFEF4444)),
                        ),
                        child: Text(
                          l10n.tr('revoked'),
                          style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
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
                            Text(
                              l10n.tr('quarantine_title'),
                              style: const TextStyle(
                                color: Color(0xFFA5B4FC),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l10n.tr('quarantine_hint'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 13),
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
                            if ((widget.identity.sas ?? '').trim().isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                key: const Key('pairing-sas-badge'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF451A03),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFF59E0B),
                                  ),
                                ),
                                child: Text(
                                  '${l10n.tr('sas_fingerprint_label')} ${widget.identity.sas}',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFFFDE68A),
                                  ),
                                ),
                              ),
                            ],
                            if ((widget.identity.serverUrl ?? '').isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                '${l10n.tr('lan_detected_prefix')} ${widget.identity.serverUrl}',
                                style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 12),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Text(
                              l10n.tr('window_retry_hint'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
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
                                  label: Text(l10n.tr('check_status')),
                                ),
                                if (widget.onCancelPairing != null)
                                  OutlinedButton.icon(
                                    onPressed: widget.onCancelPairing,
                                    icon: const Icon(Icons.undo, size: 18),
                                    label: Text(l10n.tr('cancel_retry_pairing')),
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
                        decoration: InputDecoration(
                          labelText: l10n.tr('server_id_required_label'),
                          labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: const Color(0xFF020617),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.tr('lan_discovery_hint'),
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _enrollTokenCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: l10n.tr('enrollment_token_label'),
                          labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: const Color(0xFF020617),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _qrImportCtrl,
                        style: const TextStyle(color: Colors.white),
                        onSubmitted: _applyOnboardingLink,
                        decoration: InputDecoration(
                          labelText: l10n.tr('qr_link_label'),
                          labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                          filled: true,
                          fillColor: const Color(0xFF020617),
                          border: const OutlineInputBorder(),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: l10n.tr('qr_scan_button'),
                                icon: const Icon(Icons.qr_code_scanner),
                                onPressed: () => unawaited(_scanQrCodeOrClipboard()),
                              ),
                              IconButton(
                                icon: const Icon(Icons.qr_code_2),
                                onPressed: () => _applyOnboardingLink(_qrImportCtrl.text),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
                          child: Text(
                            _showAdvanced
                                ? l10n.tr('hide_advanced')
                                : l10n.tr('show_advanced'),
                          ),
                        ),
                      ),
                      if (_showAdvanced) ...[
                        TextField(
                          controller: _serverUrlCtrl,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            labelText: l10n.tr('direct_server_url_label'),
                            labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                            filled: true,
                            fillColor: const Color(0xFF020617),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _relayUrlCtrl,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            labelText: l10n.tr('relay_url_label'),
                            labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                            filled: true,
                            fillColor: const Color(0xFF020617),
                            border: const OutlineInputBorder(),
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
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        style: (widget.branding?.primaryColor.trim().isNotEmpty == true)
                            ? FilledButton.styleFrom(
                                backgroundColor: parseAccentColorHex(widget.branding!.primaryColor),
                              )
                            : null,
                        onPressed: widget.busy ? null : _submitPairing,
                        icon: const Icon(Icons.link),
                        label: Text(widget.busy ? '...' : l10n.tr('connect')),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.tr('open_window_footer'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                    ],
                    if (widget.isTvMode && defaultTargetPlatform == TargetPlatform.android)
                      TvBootPermission(l10n),
                    if (widget.onStartOfflineDemo != null) ...[
                      const Padding(
                        padding: EdgeInsets.only(top: 12, bottom: 4),
                        child: Divider(height: 1, color: Color(0xFF1E293B)),
                      ),
                      Center(
                        child: TextButton.icon(
                          key: const Key('try-offline-demo-button'),
                          onPressed: widget.busy ? null : widget.onStartOfflineDemo,
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF94A3B8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.play_circle_outline_rounded, size: 17),
                          label: Text(
                            l10n.tr('try_offline_demo'),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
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
      ),
    );
  }
}
