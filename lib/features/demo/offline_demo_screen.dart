import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/app_localizations.dart';
import '../../core/sync/ntp_clock.dart';
import '../player/multizone_stage.dart';
import 'offline_demo_catalog.dart';

/// Full-screen, zero-network multizone showcase designed for App Review and instant
/// first-launch evaluation on iOS, iPadOS, macOS, Android, Android TV, and Desktop.
class OfflineDemoScreen extends StatefulWidget {
  final String localeCode;
  final bool enableMediaKit;
  final VoidCallback onExit;
  final OfflineDemoScenario initialScenario;
  final Directory? cacheDirectory;

  const OfflineDemoScreen({
    super.key,
    required this.localeCode,
    this.enableMediaKit = true,
    required this.onExit,
    this.initialScenario = OfflineDemoScenario.cafeRetail,
    this.cacheDirectory,
  });

  @override
  State<OfflineDemoScreen> createState() => _OfflineDemoScreenState();
}

class _OfflineDemoScreenState extends State<OfflineDemoScreen> {
  final NtpClock _clock = NtpClock();
  final FocusNode _focusNode = FocusNode();

  PreparedOfflineDemo? _prepared;
  OfflineDemoScenario _scenario = OfflineDemoScenario.cafeRetail;
  bool? _lastIsPortrait;
  String? _loadError;
  bool _preparing = false;

  @override
  void initState() {
    super.initState();
    _scenario = widget.initialScenario;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final isPortrait = size.height > size.width;
    if (_prepared == null && !_preparing && _loadError == null) {
      unawaited(_initDemo(isPortrait: isPortrait));
    } else if (_prepared != null && _lastIsPortrait != isPortrait) {
      unawaited(_rebuildManifest(scenario: _scenario, isPortrait: isPortrait));
    }
  }

  Future<void> _initDemo({required bool isPortrait}) async {
    _preparing = true;
    _lastIsPortrait = isPortrait;
    try {
      final prepared = await OfflineDemoCatalog.prepare(
        scenario: _scenario,
        isPortrait: isPortrait,
        localeCode: widget.localeCode,
        cacheDirectory: widget.cacheDirectory,
      );
      if (!mounted) {
        _cleanupDir(prepared.demoDir);
        return;
      }
      setState(() {
        _prepared = prepared;
        _preparing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _preparing = false;
      });
    }
  }

  Future<void> _rebuildManifest({
    required OfflineDemoScenario scenario,
    required bool isPortrait,
  }) async {
    final current = _prepared;
    if (current == null) return;
    _lastIsPortrait = isPortrait;
    final next = await current.withScenarioAndOrientation(
      scenario: scenario,
      isPortrait: isPortrait,
      localeCode: widget.localeCode,
    );
    if (!mounted) return;
    setState(() {
      _scenario = scenario;
      _prepared = next;
    });
  }

  void _cleanupDir(Directory dir) {
    if (widget.cacheDirectory != null) return;
    try {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } catch (_) {
      // Ignore cleanup errors on exit
    }
  }

  @override
  void dispose() {
    final prepared = _prepared;
    if (prepared != null) {
      _cleanupDir(prepared.demoDir);
    }
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations(widget.localeCode);
    final size = MediaQuery.sizeOf(context);
    final isPortrait = size.height > size.width;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onExit();
      },
      child: KeyboardListener(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack)) {
            widget.onExit();
          }
        },
        child: Directionality(
          textDirection: l10n.textDirection,
          child: Scaffold(
            backgroundColor: const Color(0xFF0A0C10),
            body: Stack(
              children: [
                Positioned.fill(
                  child: _buildStageOrLoading(l10n),
                ),
                SafeArea(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 14, 0),
                      child: _DemoFloatingToolbar(
                        l10n: l10n,
                        scenario: _scenario,
                        onSelectScenario: (next) {
                          if (next == _scenario) return;
                          unawaited(
                            _rebuildManifest(
                              scenario: next,
                              isPortrait: isPortrait,
                            ),
                          );
                        },
                        onExit: widget.onExit,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStageOrLoading(AppLocalizations l10n) {
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Color(0xFFF87171), size: 36),
              const SizedBox(height: 10),
              Text(
                _loadError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }
    final prepared = _prepared;
    if (prepared == null) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFFF59E0B)),
      );
    }
    return MultizoneStage(
      manifest: prepared.manifest,
      signedEnvelope: prepared.envelope,
      pinnedServerPubKey: prepared.pinnedServerPubKey,
      gate: prepared.gate,
      clock: _clock,
      enableMediaKit: widget.enableMediaKit,
    );
  }
}

class _DemoFloatingToolbar extends StatelessWidget {
  final AppLocalizations l10n;
  final OfflineDemoScenario scenario;
  final ValueChanged<OfflineDemoScenario> onSelectScenario;
  final VoidCallback onExit;

  const _DemoFloatingToolbar({
    required this.l10n,
    required this.scenario,
    required this.onSelectScenario,
    required this.onExit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xD90A0F1A),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFF334155)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFF10B981),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                l10n.tr('offline_demo_badge'),
                style: const TextStyle(
                  color: Color(0xFFE2E8F0),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          _ScenarioPill(
            key: const Key('demo-scene-cafe'),
            label: l10n.tr('demo_scene_cafe'),
            selected: scenario == OfflineDemoScenario.cafeRetail,
            onTap: () => onSelectScenario(OfflineDemoScenario.cafeRetail),
          ),
          _ScenarioPill(
            key: const Key('demo-scene-corporate'),
            label: l10n.tr('demo_scene_corporate'),
            selected: scenario == OfflineDemoScenario.corporateLobby,
            onTap: () => onSelectScenario(OfflineDemoScenario.corporateLobby),
          ),
          InkWell(
            key: const Key('exit-offline-demo-button'),
            onTap: onExit,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                  const SizedBox(width: 4),
                  Text(
                    l10n.tr('offline_demo_exit'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScenarioPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ScenarioPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? const Color(0xFF60A5FA) : const Color(0xFF334155),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
