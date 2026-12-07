import 'package:bonfire/theme/theme.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

/// Cross-platform hold-to-talk button for push-to-talk mode.
///
/// Tracks raw pointer events per pointer ID so transmission opens on touch-down
/// with zero gesture-arena delay, stays open across accidental multi-touch
/// brushes, and releases cleanly on pointer-up, cancel, or widget dispose.
/// [TooltipTriggerMode.manual] preserves desktop hover tooltips without
/// intercepting touch holds on iOS/Android.
class PushToTalkButton extends StatefulWidget {
  const PushToTalkButton({
    super.key,
    required this.active,
    required this.onChanged,
    this.keyLabel,
    this.compact = false,
  });

  /// Whether push-to-talk is currently transmitting (from either this button
  /// or the keyboard shortcut).
  final bool active;

  /// Called with `true` while at least one pointer holds the button and
  /// `false` once every pointer is released, cancelled, or disposed.
  final ValueChanged<bool> onChanged;

  /// Optional bound keyboard key label shown as a hint on desktop/web.
  final String? keyLabel;

  /// Compact styling for the sidebar voice bar; roomier touch target for the
  /// in-call voice control bar.
  final bool compact;

  @override
  State<PushToTalkButton> createState() => _PushToTalkButtonState();
}

class _PushToTalkButtonState extends State<PushToTalkButton> {
  final Set<int> _activePointers = <int>{};
  bool _pressed = false;

  void _sync() {
    final pressed = _activePointers.isNotEmpty;
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
    widget.onChanged(pressed);
  }

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    _sync();
  }

  void _onPointerEnd(PointerEvent event) {
    if (_activePointers.remove(event.pointer)) {
      _sync();
    }
  }

  @override
  void dispose() {
    if (_pressed) {
      _activePointers.clear();
      widget.onChanged(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final lit = _pressed || widget.active;
    final keyHint = widget.keyLabel?.trim() ?? '';
    final isTouchOnlyPlatform =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    final showKeyHint = keyHint.isNotEmpty && !isTouchOnlyPlatform;
    final idleBackground = widget.compact ? colors.foreground : colors.darkGray;
    final foreground = lit ? colors.green : colors.dirtyWhite;

    return Tooltip(
      message: 'Hold to talk',
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        label: lit ? 'Talking' : 'Hold to talk',
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerUp: _onPointerEnd,
          onPointerCancel: _onPointerEnd,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Claim horizontal drags so holding inside a mobile drawer doesn't
            // slide the drawer away and cancel the touch.
            onHorizontalDragStart: (_) {},
            child: Container(
              constraints: BoxConstraints(minHeight: widget.compact ? 32 : 40),
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 8 : 14,
                vertical: widget.compact ? 4 : 8,
              ),
              decoration: BoxDecoration(
                color: lit
                    ? colors.green.withValues(alpha: 0.25)
                    : idleBackground,
                borderRadius: BorderRadius.circular(widget.compact ? 6 : 20),
                border: Border.all(
                  color: lit
                      ? colors.green
                      : colors.gray.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.record_voice_over,
                    size: widget.compact ? 16 : 18,
                    color: foreground,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      lit ? 'Talking' : 'Hold to talk',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.labelMedium!.copyWith(color: foreground),
                    ),
                  ),
                  if (showKeyHint) ...[
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 64),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.background.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          keyHint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall!
                              .copyWith(color: colors.dirtyWhite),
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
    );
  }
}
