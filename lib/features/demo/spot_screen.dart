import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/i18n/app_localizations.dart';
import '../../core/ui/tv_focus_wrapper.dart';
import 'spot_cache.dart';

/// Opened explicitly from the demo, never from the device scheduler.
class SpotScreen extends StatefulWidget {
  const SpotScreen({super.key, required this.l10n, this.cache});
  final AppLocalizations l10n;
  final SpotCache? cache;
  @override
  State<SpotScreen> createState() => _SpotScreenState();
}

enum _Phase { checking, consent, loading, playing, failed }

class _SpotScreenState extends State<SpotScreen> {
  late final SpotCache cache = widget.cache ?? SpotCache();
  Player? player;
  VideoController? controller;
  StreamSubscription<String>? errors;
  bool muted = true;
  _Phase phase = _Phase.checking;
  String tr(String key) => widget.l10n.tr(key);

  @override
  void initState() {
    super.initState();
    unawaited(_prepare(false));
  }

  void fail() {
    if (!mounted) return;
    setState(() => phase = _Phase.failed);
    unawaited(player?.pause());
  }

  Future<void> _prepare(bool consent) async {
    try {
      if (consent) setState(() => phase = _Phase.loading);
      File? file = await cache.cached();
      if (!mounted) return;
      if (file == null) {
        if (!consent) {
          setState(() => phase = _Phase.consent);
          return;
        }
        file = await cache.download();
      }
      if (!mounted) return;
      final p = Player(configuration: const PlayerConfiguration(muted: true));
      player = p;
      controller = VideoController(p);
      errors = p.stream.error.listen((message) {
        if (message.isNotEmpty) fail();
      });
      await p.setVolume(0);
      if (!mounted || phase == _Phase.failed) return;
      await p.setPlaylistMode(PlaylistMode.single);
      if (!mounted || phase == _Phase.failed) return;
      await p.open(Media(file.path)).timeout(const Duration(seconds: 12));
      if (!mounted || phase == _Phase.failed) return;
      setState(() => phase = _Phase.playing);
    } catch (_) {
      fail();
    }
  }

  @override
  void dispose() {
    cache.cancel();
    unawaited(errors?.cancel());
    unawaited(player?.dispose());
    super.dispose();
  }

  void close() => Navigator.of(context).pop();
  Future<void> toggle() async {
    final next = !muted;
    try {
      await player?.setVolume(next ? 0 : 80);
      if (mounted) setState(() => muted = next);
    } catch (_) {
      fail();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = phase == _Phase.playing;
    final consent = phase == _Phase.consent;
    return Directionality(
      textDirection: widget.l10n.textDirection,
      child: Scaffold(
        backgroundColor: const Color(0xff0b101b),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (ready)
              Video(
                controller: controller!,
                controls: NoVideoControls,
                fit: BoxFit.contain,
              )
            else
              Center(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'This easy · EN',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (consent || phase == _Phase.failed)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: Text(
                              tr(consent ? 'spot_consent' : 'spot_error'),
                              textAlign: TextAlign.center,
                            ),
                          )
                        else
                          const CircularProgressIndicator(),
                        const SizedBox(height: 84),
                      ],
                    ),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                child: TvFocusableScope(
                  onBack: close,
                  child: Wrap(
                    key: ValueKey(phase),
                    spacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      if (consent)
                        FilledButton.icon(
                          autofocus: true,
                          onPressed: () => unawaited(_prepare(true)),
                          icon: const Icon(Icons.download),
                          label: const Text('3.13 MB'),
                        ),
                      if (ready)
                        FilledButton.icon(
                          autofocus: true,
                          onPressed: toggle,
                          icon: Icon(
                            muted ? Icons.volume_off : Icons.volume_up,
                          ),
                          label: Text(muted ? 'Audio OFF' : 'Audio ON'),
                        ),
                      FilledButton.tonal(
                        autofocus: !ready && !consent,
                        onPressed: close,
                        child: const Icon(Icons.close, semanticLabel: 'Close'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
