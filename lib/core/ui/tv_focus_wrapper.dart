import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Computes TV overscan-safe padding (5% on each edge for TV viewports, 0 elsewhere).
EdgeInsets tvOverscanPadding(Size viewport, {required bool isTv}) {
  if (!isTv || viewport.width <= 0 || viewport.height <= 0) {
    return EdgeInsets.zero;
  }
  return EdgeInsets.symmetric(
    horizontal: viewport.width * 0.05,
    vertical: viewport.height * 0.05,
  );
}

class _NavigateIntent extends Intent {
  final TraversalDirection direction;
  const _NavigateIntent(this.direction);
}

class _BackIntent extends Intent {
  const _BackIntent();
}

/// Wraps Onboarding, Settings, and Diagnostic menus with full TV D-Pad traversal,
/// `Select`/`Enter` activation, `#2563EB` focus outlines, and optional 5% overscan safe padding.
class TvFocusableScope extends StatelessWidget {
  final Widget child;
  final VoidCallback? onBack;
  final bool applyOverscanSafeArea;

  const TvFocusableScope({
    super.key,
    required this.child,
    this.onBack,
    this.applyOverscanSafeArea = false,
  });

  static ThemeData applyFocusTheme(ThemeData base) {
    return base.copyWith(
      focusColor: const Color(0x402563EB),
      highlightColor: const Color(0x282563EB),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          side: WidgetStateBorderSide.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Color(0xFF2563EB), width: 2.5);
            }
            return BorderSide.none;
          }),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: WidgetStateBorderSide.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Color(0xFF2563EB), width: 2.5);
            }
            return const BorderSide(color: Color(0xFF334155));
          }),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          side: WidgetStateBorderSide.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Color(0xFF93C5FD), width: 2.5);
            }
            return BorderSide.none;
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final safePadding = tvOverscanPadding(size, isTv: applyOverscanSafeArea);

    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.enter): const ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.numpadEnter): const ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.arrowUp):
            const _NavigateIntent(TraversalDirection.up),
        const SingleActivator(LogicalKeyboardKey.arrowDown):
            const _NavigateIntent(TraversalDirection.down),
        const SingleActivator(LogicalKeyboardKey.arrowLeft):
            const _NavigateIntent(TraversalDirection.left),
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            const _NavigateIntent(TraversalDirection.right),
        const SingleActivator(LogicalKeyboardKey.goBack): const _BackIntent(),
        const SingleActivator(LogicalKeyboardKey.escape): const _BackIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _NavigateIntent: CallbackAction<_NavigateIntent>(
            onInvoke: (intent) {
              FocusManager.instance.primaryFocus
                  ?.focusInDirection(intent.direction);
              return null;
            },
          ),
          _BackIntent: CallbackAction<_BackIntent>(
            onInvoke: (_) {
              onBack?.call();
              return null;
            },
          ),
        },
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Theme(
            data: applyFocusTheme(Theme.of(context)),
            child: Padding(
              padding: safePadding,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Visual highlight container drawing a crisp `#2563EB` focus border when a
/// child control receives D-Pad or keyboard focus.
class TvFocusRing extends StatefulWidget {
  final Widget child;
  final VoidCallback? onActivate;
  final double borderRadius;

  const TvFocusRing({
    super.key,
    required this.child,
    this.onActivate,
    this.borderRadius = 10,
  });

  @override
  State<TvFocusRing> createState() => _TvFocusRingState();
}

class _TvFocusRingState extends State<TvFocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      onShowFocusHighlight: (focused) => setState(() => _focused = focused),
      actions: widget.onActivate != null
          ? <Type, Action<Intent>>{
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onActivate?.call();
                  return null;
                },
              ),
            }
          : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(
            color: _focused ? const Color(0xFF2563EB) : Colors.transparent,
            width: 2.5,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}
