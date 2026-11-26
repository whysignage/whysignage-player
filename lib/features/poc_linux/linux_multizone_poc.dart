import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/sync/deterministic_sync.dart';
import '../../core/sync/ntp_clock.dart';
import '../player/signage_webview.dart';

/// Week 1-2 Linux Desktop PoC: simultaneous dual media_kit video zones + z-ordered WebView/ticker overlay.
class LinuxMultizonePocScreen extends StatefulWidget {
  final bool enableMediaKit;
  final VoidCallback? onBack;

  const LinuxMultizonePocScreen({
    super.key,
    this.enableMediaKit = true,
    this.onBack,
  });

  @override
  State<LinuxMultizonePocScreen> createState() => _LinuxMultizonePocScreenState();
}

class _LinuxMultizonePocScreenState extends State<LinuxMultizonePocScreen> {
  Player? _playerA;
  Player? _playerB;
  VideoController? _ctrlA;
  VideoController? _ctrlB;

  bool _audioA = true;
  final double _volA = 80;
  bool _audioB = false;
  final double _volB = 0;
  bool _overlayAbove = true;

  final NtpClock _clock = NtpClock();
  Timer? _hudTimer;
  SyncPlaybackState? _syncState;

  @override
  void initState() {
    super.initState();
    if (widget.enableMediaKit) {
      try {
        _playerA = Player();
        _playerB = Player();
        _ctrlA = VideoController(_playerA!);
        _ctrlB = VideoController(_playerB!);
        _playerA!.setVolume(_audioA ? _volA : 0);
        _playerB!.setVolume(_audioB ? _volB : 0);
      } catch (_) {
        _playerA = null;
        _playerB = null;
      }
    }

    _updateHud();
    _hudTimer = Timer.periodic(const Duration(milliseconds: 250), (_) => _updateHud());
  }

  void _updateHud() {
    final st = DeterministicSyncEngine.computePlaybackState(
      nowUtcMs: _clock.nowUtcMs(),
      epochAnchorMs: 1767225600000,
      items: const [
        SyncItem(id: 'zone-clip-1', durationMs: 10000),
        SyncItem(id: 'zone-clip-2', durationMs: 15000),
      ],
    );
    if (mounted) {
      setState(() => _syncState = st);
    }
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    _playerA?.dispose();
    _playerB?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overlayWidget = Positioned(
      left: 24,
      right: 24,
      bottom: 24,
      height: 110,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF6366F1), width: 1.5),
          color: const Color(0xCC0F172A),
        ),
        child: const SignageWebView(
          url: 'https://whysignage.com/widgets/hello-ticker',
          interactive: true,
          allowedActions: ['events.emit'],
        ),
      ),
    );

    final videoZoneA = Expanded(
      flex: 6,
      child: Container(
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF334155)),
        ),
        child: _ctrlA != null
            ? Video(controller: _ctrlA!)
            : const Center(
                child: Text(
                  'Zona Video A (libmpv VA-API/NVDEC)',
                  style: TextStyle(color: Colors.white),
                ),
              ),
      ),
    );

    final videoZoneB = Expanded(
      flex: 4,
      child: Container(
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF334155)),
        ),
        child: _ctrlB != null
            ? Video(controller: _ctrlB!)
            : const Center(
                child: Text(
                  'Zona Video B (Simultanea)',
                  style: TextStyle(color: Colors.white),
                ),
              ),
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFF020617),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: const Text('Linux Desktop Multizone PoC (media_kit + WebView)'),
        leading: widget.onBack != null
            ? IconButton(icon: const Icon(Icons.arrow_back), onPressed: widget.onBack)
            : null,
        actions: [
          TextButton.icon(
            onPressed: () => setState(() => _overlayAbove = !_overlayAbove),
            icon: const Icon(Icons.flip_to_front, color: Color(0xFF818CF8)),
            label: Text(
              _overlayAbove ? 'Z-Order: WebView Sopra' : 'Z-Order: WebView Sotto',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: const Color(0xFF0F172A),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Sync Epoch Item #${_syncState?.itemIndex ?? 0} • Offset ${_syncState?.seekOffsetMs ?? 0}ms • NTP ${_clock.offsetMs}ms',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: Color(0xFFA5B4FC)),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: _audioA,
                      onChanged: (v) {
                        setState(() => _audioA = v);
                        _playerA?.setVolume(v ? _volA : 0);
                      },
                    ),
                    Text('Audio A (${_volA.round()}%)', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: _audioB,
                      onChanged: (v) {
                        setState(() => _audioB = v);
                        _playerB?.setVolume(v ? _volB : 0);
                      },
                    ),
                    Text('Audio B (${_volB.round()}%)', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                if (!_overlayAbove) overlayWidget,
                Row(children: [videoZoneA, videoZoneB]),
                if (_overlayAbove) overlayWidget,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
