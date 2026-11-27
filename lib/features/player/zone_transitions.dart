import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/models/manifest.dart';

enum ZoneTransitionType {
  none,
  fade,
  fadeBlack,
  slide,
  cover,
  wipe,
  zoom,
  flip,
  cube,
  iris,
  blur,
}

enum TransitionDirection {
  left,
  right,
  up,
  down,
}

ZoneTransitionType parseZoneTransitionType(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'none':
      return ZoneTransitionType.none;
    case 'fade_black':
      return ZoneTransitionType.fadeBlack;
    case 'slide':
      return ZoneTransitionType.slide;
    case 'cover':
      return ZoneTransitionType.cover;
    case 'wipe':
      return ZoneTransitionType.wipe;
    case 'zoom':
      return ZoneTransitionType.zoom;
    case 'flip':
      return ZoneTransitionType.flip;
    case 'cube':
      return ZoneTransitionType.cube;
    case 'iris':
      return ZoneTransitionType.iris;
    case 'blur':
      return ZoneTransitionType.blur;
    case 'fade':
    default:
      return ZoneTransitionType.fade;
  }
}

TransitionDirection parseTransitionDirection(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'right':
      return TransitionDirection.right;
    case 'up':
      return TransitionDirection.up;
    case 'down':
      return TransitionDirection.down;
    case 'left':
    default:
      return TransitionDirection.left;
  }
}

Duration zoneTransitionDuration(ZoneTransitionType type) {
  switch (type) {
    case ZoneTransitionType.none:
      return Duration.zero;
    case ZoneTransitionType.fade:
      return const Duration(milliseconds: 650);
    case ZoneTransitionType.fadeBlack:
      return const Duration(milliseconds: 800);
    case ZoneTransitionType.slide:
    case ZoneTransitionType.cover:
    case ZoneTransitionType.zoom:
      return const Duration(milliseconds: 450);
    case ZoneTransitionType.wipe:
      return const Duration(milliseconds: 800);
    case ZoneTransitionType.flip:
    case ZoneTransitionType.iris:
    case ZoneTransitionType.blur:
      return const Duration(milliseconds: 700);
    case ZoneTransitionType.cube:
      return const Duration(milliseconds: 750);
  }
}

/// Resolves the active transition between [previousItem] and [nextItem].
/// Priority:
/// 1) Explicit per-slot override between previousItem and nextItem (`previousItem.transitionOverride == true`)
/// 2) Legacy per-item explicit transition on `previousItem` (preserving backward compatibility)
/// 3) Playlist-level `defaultTransition` / `defaultTransitionDirection`
/// 4) `nextItem` transition or `('fade', 'left')`
({ZoneTransitionType type, TransitionDirection direction}) resolveTransitionBetween({
  PlaylistSpec? playlist,
  PlaylistItemSpec? previousItem,
  PlaylistItemSpec? nextItem,
}) {
  final defaultDir = playlist?.defaultTransitionDirection.isNotEmpty == true
      ? playlist!.defaultTransitionDirection
      : 'left';
  final defaultType = playlist?.defaultTransition.isNotEmpty == true
      ? playlist!.defaultTransition
      : 'fade';

  if (previousItem != null &&
      previousItem.transitionOverride &&
      previousItem.transition.isNotEmpty) {
    final dir = previousItem.transitionDirection.isNotEmpty
        ? previousItem.transitionDirection
        : defaultDir;
    return (
      type: parseZoneTransitionType(previousItem.transition),
      direction: parseTransitionDirection(dir),
    );
  }

  if (previousItem != null && previousItem.transition.isNotEmpty) {
    final dir = previousItem.transitionDirection.isNotEmpty
        ? previousItem.transitionDirection
        : defaultDir;
    return (
      type: parseZoneTransitionType(previousItem.transition),
      direction: parseTransitionDirection(dir),
    );
  }

  if (playlist != null && playlist.defaultTransition.isNotEmpty) {
    return (
      type: parseZoneTransitionType(defaultType),
      direction: parseTransitionDirection(defaultDir),
    );
  }

  if (nextItem != null && nextItem.transition.isNotEmpty) {
    final dir = nextItem.transitionDirection.isNotEmpty
        ? nextItem.transitionDirection
        : defaultDir;
    return (
      type: parseZoneTransitionType(nextItem.transition),
      direction: parseTransitionDirection(dir),
    );
  }

  return (type: ZoneTransitionType.fade, direction: TransitionDirection.left);
}

Offset _incomingBeginOffset(TransitionDirection dir) {
  switch (dir) {
    case TransitionDirection.left:
      return const Offset(1.0, 0);
    case TransitionDirection.right:
      return const Offset(-1.0, 0);
    case TransitionDirection.up:
      return const Offset(0, 1.0);
    case TransitionDirection.down:
      return const Offset(0, -1.0);
  }
}

Offset _outgoingEndOffset(TransitionDirection dir) {
  switch (dir) {
    case TransitionDirection.left:
      return const Offset(-1.0, 0);
    case TransitionDirection.right:
      return const Offset(1.0, 0);
    case TransitionDirection.up:
      return const Offset(0, -1.0);
    case TransitionDirection.down:
      return const Offset(0, 1.0);
  }
}

Widget _applyDepthShade(Widget child, double darkAlpha) {
  final alpha = darkAlpha.clamp(0.0, 0.65);
  if (alpha <= 0.005) return child;
  return Stack(
    fit: StackFit.expand,
    children: [
      child,
      IgnorePointer(
        child: ColoredBox(color: Colors.black.withValues(alpha: alpha)),
      ),
    ],
  );
}

Widget _buildCubeTransition({
  required TransitionDirection direction,
  required bool isIncoming,
  required Widget child,
  required Animation<double> animation,
}) {
  final curved = CurvedAnimation(
    parent: animation,
    curve: Curves.easeInOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );
  return LayoutBuilder(
    builder: (context, constraints) {
      final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
      final h = constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
      return AnimatedBuilder(
        animation: curved,
        builder: (context, inner) {
          final safeInner = inner ?? child;
          final raw = curved.value.clamp(0.0, 1.0);
          final p = isIncoming ? raw : (1.0 - raw);
          if (isIncoming && p >= 0.999) {
            return safeInner;
          }
          if ((isIncoming && p <= 0.001) || (!isIncoming && p >= 0.999)) {
            return const SizedBox.shrink();
          }

          final double halfPi = math.pi / 2.0;
          Offset offset = Offset.zero;
          Alignment alignment = Alignment.center;
          final m = Matrix4.identity()..setEntry(3, 2, 0.0012);

          switch (direction) {
            case TransitionDirection.left:
              if (isIncoming) {
                offset = Offset((1.0 - p) * w, 0);
                alignment = Alignment.centerLeft;
                m.rotateY(-(1.0 - p) * halfPi);
              } else {
                offset = Offset(-p * w, 0);
                alignment = Alignment.centerRight;
                m.rotateY(p * halfPi);
              }
            case TransitionDirection.right:
              if (isIncoming) {
                offset = Offset(-(1.0 - p) * w, 0);
                alignment = Alignment.centerRight;
                m.rotateY((1.0 - p) * halfPi);
              } else {
                offset = Offset(p * w, 0);
                alignment = Alignment.centerLeft;
                m.rotateY(-p * halfPi);
              }
            case TransitionDirection.up:
              if (isIncoming) {
                offset = Offset(0, (1.0 - p) * h);
                alignment = Alignment.topCenter;
                m.rotateX((1.0 - p) * halfPi);
              } else {
                offset = Offset(0, -p * h);
                alignment = Alignment.bottomCenter;
                m.rotateX(-p * halfPi);
              }
            case TransitionDirection.down:
              if (isIncoming) {
                offset = Offset(0, -(1.0 - p) * h);
                alignment = Alignment.bottomCenter;
                m.rotateX(-(1.0 - p) * halfPi);
              } else {
                offset = Offset(0, p * h);
                alignment = Alignment.topCenter;
                m.rotateX(p * halfPi);
              }
          }

          final shadeAlpha = (isIncoming ? (1.0 - p) : p) * 0.35;
          return Transform.translate(
            offset: offset,
            child: Transform(
              alignment: alignment,
              transform: m,
              child: _applyDepthShade(safeInner, shadeAlpha),
            ),
          );
        },
        child: child,
      );
    },
  );
}

/// Builds a distinct animated transition widget for cross-content zone transitions.
Widget buildZoneTransitionWidget({
  required ZoneTransitionType type,
  required TransitionDirection direction,
  required bool isIncoming,
  required Widget child,
  required Animation<double> animation,
}) {
  switch (type) {
    case ZoneTransitionType.none:
      return child;

    case ZoneTransitionType.fade:
      // Pure opacity cross-fade with symmetric easing and zero translation.
      return FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: Curves.easeInOut,
          reverseCurve: Curves.easeInOut,
        ),
        child: child,
      );

    case ZoneTransitionType.fadeBlack:
      // Smooth dip through solid black:
      // t = 0.00..0.45: outgoing stays below while a black scrim fades 0 -> 1 on top.
      // t = 0.45..0.55: solid black beat as outgoing swaps cleanly to incoming.
      // t = 0.55..1.00: incoming sits below while black scrim fades 1 -> 0.
      if (!isIncoming) {
        return AnimatedBuilder(
          animation: animation,
          builder: (context, inner) {
            if (animation.value < 0.5) {
              return const SizedBox.shrink();
            }
            return inner ?? child;
          },
          child: child,
        );
      }
      return AnimatedBuilder(
        animation: animation,
        builder: (context, inner) {
          final safeInner = inner ?? child;
          final v = animation.value.clamp(0.0, 1.0);
          if (v >= 0.999) {
            return safeInner;
          }
          if (v < 0.45) {
            final blackOpacity = Curves.easeInOut.transform((v / 0.45).clamp(0.0, 1.0));
            return ColoredBox(color: Colors.black.withValues(alpha: blackOpacity));
          }
          if (v <= 0.55) {
            return const ColoredBox(color: Colors.black);
          }
          final blackOpacity =
              1.0 - Curves.easeInOut.transform(((v - 0.55) / 0.45).clamp(0.0, 1.0));
          return Stack(
            fit: StackFit.expand,
            children: [
              safeInner,
              IgnorePointer(
                child: ColoredBox(color: Colors.black.withValues(alpha: blackOpacity)),
              ),
            ],
          );
        },
        child: child,
      );

    case ZoneTransitionType.slide:
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOutCubic,
        reverseCurve: Curves.easeInOutCubic,
      );
      final tween = isIncoming
          ? Tween<Offset>(begin: _incomingBeginOffset(direction), end: Offset.zero)
          : Tween<Offset>(begin: _outgoingEndOffset(direction), end: Offset.zero);
      return SlideTransition(position: tween.animate(curved), child: child);

    case ZoneTransitionType.cover:
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeOutCubic,
      );
      if (!isIncoming) {
        return AnimatedBuilder(
          animation: curved,
          builder: (context, inner) {
            final safeInner = inner ?? child;
            final shade = (1.0 - curved.value).clamp(0.0, 1.0) * 0.35;
            return _applyDepthShade(safeInner, shade);
          },
          child: child,
        );
      }
      return SlideTransition(
        position: Tween<Offset>(begin: _incomingBeginOffset(direction), end: Offset.zero)
            .animate(curved),
        child: child,
      );

    case ZoneTransitionType.wipe:
      if (!isIncoming) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOutCubic,
        reverseCurve: Curves.easeInOutCubic,
      );
      return AnimatedBuilder(
        animation: curved,
        builder: (context, inner) {
          return ClipRect(
            clipper: WipeClipper(
              progress: curved.value,
              direction: direction,
            ),
            child: inner,
          );
        },
        child: child,
      );

    case ZoneTransitionType.zoom:
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOutCubic,
        reverseCurve: Curves.easeInOutCubic,
      );
      if (isIncoming) {
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.85, end: 1.0).animate(curved),
            child: child,
          ),
        );
      }
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 1.12, end: 1.0).animate(curved),
          child: child,
        ),
      );

    case ZoneTransitionType.flip:
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOutCubic,
        reverseCurve: Curves.easeInOutCubic,
      );
      final isVertical =
          direction == TransitionDirection.up || direction == TransitionDirection.down;
      final sign =
          (direction == TransitionDirection.right || direction == TransitionDirection.down)
              ? -1.0
              : 1.0;
      return AnimatedBuilder(
        animation: curved,
        builder: (context, inner) {
          final safeInner = inner ?? child;
          final v = curved.value;
          if (v < 0.5) {
            return const SizedBox.shrink();
          }
          if (v >= 0.999) {
            return safeInner;
          }
          final angle = (1.0 - v) * math.pi * (isIncoming ? sign : -sign);
          final m = Matrix4.identity()..setEntry(3, 2, 0.0012);
          if (isVertical) {
            m.rotateX(angle);
          } else {
            m.rotateY(angle);
          }
          final shade = ((1.0 - v) * 0.7).clamp(0.0, 0.35);
          return Transform(
            alignment: Alignment.center,
            transform: m,
            child: _applyDepthShade(safeInner, shade),
          );
        },
        child: child,
      );

    case ZoneTransitionType.cube:
      return _buildCubeTransition(
        direction: direction,
        isIncoming: isIncoming,
        child: child,
        animation: animation,
      );

    case ZoneTransitionType.iris:
      if (!isIncoming) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOutCubic,
        reverseCurve: Curves.easeInOutCubic,
      );
      return AnimatedBuilder(
        animation: curved,
        builder: (context, inner) {
          final safeInner = inner ?? child;
          if (curved.value >= 0.999) {
            return safeInner;
          }
          return ClipPath(
            clipper: IrisClipper(progress: curved.value),
            child: safeInner,
          );
        },
        child: child,
      );

    case ZoneTransitionType.blur:
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeInOut,
        reverseCurve: Curves.easeInOut,
      );
      return AnimatedBuilder(
        animation: curved,
        builder: (context, inner) {
          final safeInner = inner ?? child;
          final v = curved.value.clamp(0.0, 1.0);
          if (v >= 0.999) {
            return safeInner;
          }
          final sigma = (1.0 - v) * 12.0;
          return Opacity(
            opacity: v,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: safeInner,
            ),
          );
        },
        child: child,
      );
  }
}

/// Synchronized two-slot transition container driving both outgoing (1 -> 0) and
/// incoming (0 -> 1) animations from a single AnimationController with identical duration.
class ZoneTransitionSwitcher extends StatefulWidget {
  final Widget child;
  final ZoneTransitionType transitionType;
  final TransitionDirection transitionDirection;

  const ZoneTransitionSwitcher({
    super.key,
    required this.child,
    required this.transitionType,
    required this.transitionDirection,
  });

  Duration get duration => zoneTransitionDuration(transitionType);

  @override
  State<ZoneTransitionSwitcher> createState() => _ZoneTransitionSwitcherState();
}

class _ZoneTransitionSwitcherState extends State<ZoneTransitionSwitcher>
    with SingleTickerProviderStateMixin {
  Widget? _outgoingChild;
  late Widget _currentChild;
  late ZoneTransitionType _activeType;
  late TransitionDirection _activeDirection;
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _currentChild = widget.child;
    _activeType = widget.transitionType;
    _activeDirection = widget.transitionDirection;
    _controller = AnimationController(vsync: this, value: 1.0);
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _outgoingChild != null) {
        setState(() {
          _outgoingChild = null;
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant ZoneTransitionSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child.key != _currentChild.key) {
      _outgoingChild = _currentChild;
      _currentChild = widget.child;
      _activeType = widget.transitionType;
      _activeDirection = widget.transitionDirection;
      final dur = zoneTransitionDuration(_activeType);
      if (dur == Duration.zero) {
        _outgoingChild = null;
        _controller.stop();
        _controller.value = 1.0;
      } else {
        _controller.duration = dur;
        _controller.forward(from: 0.0);
      }
    } else {
      _currentChild = widget.child;
      if (!_controller.isAnimating) {
        _activeType = widget.transitionType;
        _activeDirection = widget.transitionDirection;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outgoing = _outgoingChild;
    final incomingWidget = KeyedSubtree(
      key: ValueKey<Object?>(_currentChild.key ?? 'current'),
      child: buildZoneTransitionWidget(
        type: _activeType,
        direction: _activeDirection,
        isIncoming: true,
        child: _currentChild,
        animation: _controller,
      ),
    );
    if (outgoing == null) {
      return Stack(
        fit: StackFit.expand,
        children: [incomingWidget],
      );
    }
    final outgoingWidget = KeyedSubtree(
      key: ValueKey<Object?>(outgoing.key ?? 'outgoing'),
      child: buildZoneTransitionWidget(
        type: _activeType,
        direction: _activeDirection,
        isIncoming: false,
        child: outgoing,
        animation: ReverseAnimation(_controller),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [outgoingWidget, incomingWidget],
    );
  }
}

/// Progressive rectangular clipper used by [ZoneTransitionType.wipe] inside tight Stack constraints.
class WipeClipper extends CustomClipper<Rect> {
  final double progress;
  final TransitionDirection direction;

  const WipeClipper({
    required this.progress,
    required this.direction,
  });

  @override
  Rect getClip(Size size) {
    final p = progress.clamp(0.0, 1.0);
    switch (direction) {
      case TransitionDirection.left:
        final w = size.width * p;
        return Rect.fromLTWH(size.width - w, 0, w, size.height);
      case TransitionDirection.right:
        return Rect.fromLTWH(0, 0, size.width * p, size.height);
      case TransitionDirection.up:
        final h = size.height * p;
        return Rect.fromLTWH(0, size.height - h, size.width, h);
      case TransitionDirection.down:
        return Rect.fromLTWH(0, 0, size.width, size.height * p);
    }
  }

  @override
  bool shouldReclip(covariant WipeClipper oldClipper) =>
      oldClipper.progress != progress || oldClipper.direction != direction;
}

/// Progressive circular iris reveal clipper centered on the zone.
class IrisClipper extends CustomClipper<Path> {
  final double progress;

  const IrisClipper({required this.progress});

  @override
  Path getClip(Size size) {
    final p = progress.clamp(0.0, 1.0);
    final halfW = size.width / 2.0;
    final halfH = size.height / 2.0;
    final maxRadius = math.sqrt(halfW * halfW + halfH * halfH);
    final radius = maxRadius * p;
    final center = Offset(halfW, halfH);
    return Path()..addOval(Rect.fromCircle(center: center, radius: radius));
  }

  @override
  bool shouldReclip(covariant IrisClipper oldClipper) =>
      oldClipper.progress != progress;
}
