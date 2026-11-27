import 'dart:math' as math;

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
      return const Duration(milliseconds: 700);
    case ZoneTransitionType.slide:
    case ZoneTransitionType.cover:
    case ZoneTransitionType.zoom:
      return const Duration(milliseconds: 450);
    case ZoneTransitionType.wipe:
      return const Duration(milliseconds: 800);
    case ZoneTransitionType.flip:
      return const Duration(milliseconds: 500);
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
      // Pure opacity cross-fade with zero translation.
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeInOut),
        child: child,
      );

    case ZoneTransitionType.fadeBlack:
      // Outgoing fades cleanly to 0 in first half; incoming fades cleanly from 0 in second half.
      final curved = isIncoming
          ? CurvedAnimation(
              parent: animation,
              curve: const Interval(0.45, 1.0, curve: Curves.easeIn),
            )
          : CurvedAnimation(
              parent: animation,
              curve: const Interval(0.55, 1.0, curve: Curves.easeOut),
            );
      return FadeTransition(opacity: curved, child: child);

    case ZoneTransitionType.slide:
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeInOutCubic);
      final tween = isIncoming
          ? Tween<Offset>(begin: _incomingBeginOffset(direction), end: Offset.zero)
          : Tween<Offset>(begin: _outgoingEndOffset(direction), end: Offset.zero);
      return SlideTransition(position: tween.animate(curved), child: child);

    case ZoneTransitionType.cover:
      if (!isIncoming) {
        return child;
      }
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return SlideTransition(
        position: Tween<Offset>(begin: _incomingBeginOffset(direction), end: Offset.zero)
            .animate(curved),
        child: child,
      );

    case ZoneTransitionType.wipe:
      if (!isIncoming) {
        return child;
      }
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeInOutCubic);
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
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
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
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeInOutCubic);
      final isVertical =
          direction == TransitionDirection.up || direction == TransitionDirection.down;
      final sign =
          (direction == TransitionDirection.right || direction == TransitionDirection.down)
              ? -1.0
              : 1.0;
      return AnimatedBuilder(
        animation: curved,
        builder: (context, inner) {
          final v = curved.value;
          if (v < 0.5) {
            return const SizedBox.shrink();
          }
          final angle = (1.0 - v) * math.pi * (isIncoming ? sign : -sign);
          final m = Matrix4.identity()..setEntry(3, 2, 0.0012);
          if (isVertical) {
            m.rotateX(angle);
          } else {
            m.rotateY(angle);
          }
          return Transform(
            alignment: Alignment.center,
            transform: m,
            child: inner,
          );
        },
        child: child,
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
