import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/app_localizations.dart';
import '../../core/sync/ntp_clock.dart';
import '../../core/ui/tv_focus_wrapper.dart';
import '../player/multizone_stage.dart';
import 'offline_demo_catalog.dart';
import 'spot_screen.dart';

/// Local scenes work offline. The English spot downloads only on request.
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
      child: Directionality(
        textDirection: l10n.textDirection,
        child: Scaffold(
          backgroundColor: const Color(0xFF0A0C10),
          body: Stack(
            children: [
              Positioned.fill(child: _buildStageOrLoading(l10n)),
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 14, 0),
                    child: TvFocusableScope(
                      onBack: widget.onExit,
                      child: _DemoFloatingToolbar(
                        l10n: l10n,
                        scenario: _scenario,
                        initialScenario: widget.initialScenario,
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
              ),
            ],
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
              const Icon(
                Icons.error_outline,
                color: Color(0xFFF87171),
                size: 36,
              ),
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
  final OfflineDemoScenario initialScenario;
  final ValueChanged<OfflineDemoScenario> onSelectScenario;
  final VoidCallback onExit;

  const _DemoFloatingToolbar({
    required this.l10n,
    required this.scenario,
    required this.initialScenario,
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
      // Keep remote traversal deterministic when the toolbar wraps.
      child: CallbackShortcuts(
        bindings: {
          SingleActivator(
            l10n.isRtl
                ? LogicalKeyboardKey.arrowLeft
                : LogicalKeyboardKey.arrowRight,
          ): () {
            FocusManager.instance.primaryFocus?.nextFocus();
          },
          SingleActivator(
            l10n.isRtl
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft,
          ): () {
            FocusManager.instance.primaryFocus?.previousFocus();
          },
        },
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
            _DemoToolbarButton(
              key: const Key('demo-scene-cafe'),
              label: l10n.tr('demo_scene_cafe'),
              selected: scenario == OfflineDemoScenario.cafeRetail,
              autofocus: initialScenario == OfflineDemoScenario.cafeRetail,
              onPressed: () => onSelectScenario(OfflineDemoScenario.cafeRetail),
            ),
            _DemoToolbarButton(
              key: const Key('demo-scene-corporate'),
              label: l10n.tr('demo_scene_corporate'),
              selected: scenario == OfflineDemoScenario.corporateLobby,
              autofocus: initialScenario == OfflineDemoScenario.corporateLobby,
              onPressed: () =>
                  onSelectScenario(OfflineDemoScenario.corporateLobby),
            ),
            if (Platform.isAndroid || Platform.isMacOS || Platform.isWindows)
              _DemoToolbarButton(
                key: const Key('demo-this-easy'),
                label: 'This easy · EN',
                icon: Icons.download_rounded,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SpotScreen(l10n: l10n),
                  ),
                ),
              ),
            _DemoToolbarButton(
              key: const Key('exit-offline-demo-button'),
              label: l10n.tr('offline_demo_exit'),
              icon: Icons.close_rounded,
              onPressed: onExit,
            ),
          ],
        ),
      ),
    );
  }
}

class _DemoToolbarButton extends StatelessWidget {
  final String label;
  final bool selected;
  final bool autofocus;
  final IconData? icon;
  final VoidCallback onPressed;

  const _DemoToolbarButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.autofocus = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final isExit = icon != null;
    return TextButton(
      autofocus: autofocus,
      onPressed: onPressed,
      style:
          TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: selected
                ? const Color(0xFF2563EB)
                : (isExit ? const Color(0xFF1E293B) : Colors.transparent),
            foregroundColor: selected || isExit
                ? Colors.white
                : const Color(0xFFCBD5E1),
            textStyle: TextStyle(
              fontSize: 11.5,
              fontWeight: selected || isExit
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ).copyWith(
            side: WidgetStateProperty.resolveWith<BorderSide>((states) {
              if (states.contains(WidgetState.focused)) {
                return const BorderSide(color: Colors.white, width: 2);
              }
              return BorderSide(
                color: selected
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFF334155),
              );
            }),
          ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14), const SizedBox(width: 4)],
          Text(label),
        ],
      ),
    );
  }
}
