import 'dart:math' as math;

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/messaging/controllers/accord_emojis.dart';
import 'package:bonfire/features/messaging/utils/emoji_catalog.dart';
import 'package:bonfire/features/messaging/views/message_media_gate.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/shared/components/horizontal_wheel_scroll.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/pointer_anchor.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_platform/universal_platform.dart';

part 'emoji_picker/panel.dart';

/// The accent color used for super reactions and the super-reaction picker
/// toggle.
Color superReactionColor(BonfireThemeExtension colors) =>
    Color.lerp(colors.primary, const Color(0xFFFFC857), 0.5)!;

/// The user's selection from the emoji picker. [id] is null for built-in
/// unicode emoji (where [char] is the character to insert/react with — with
/// the chosen skin tone applied); for a custom space emoji [id] is set,
/// [char] is empty, and [imageUrl] points at the rendered glyph.
class EmojiPick {
  const EmojiPick({
    required this.name,
    this.char = '',
    this.id,
    this.imageUrl,
    this.superReaction = false,
  });

  final String name;
  final String char;
  final String? id;
  final String? imageUrl;

  /// True when the user picked this emoji with the super-reaction toggle on.
  final bool superReaction;

  bool get isCustom => id != null;

  /// The text inserted into the composer: the char for built-ins, or a
  /// `:name:` shortcode for custom emoji.
  String get composerText => isCustom ? ':$name:' : char;

  /// What a reaction toggle is given: the glyph itself for built-ins (so a
  /// skin tone survives), the name for custom emoji (paired with [id]).
  String get reactionName => isCustom ? name : char;

  /// The token stored in the recents list, from which [_pickFromRecent] can
  /// reconstruct this pick.
  String get recentToken => isCustom ? '$name:$id' : char;
}

/// Width and height of the desktop popover.
const Size _kPopoverSize = Size(432, 448);

/// Minimum shortest side (in logical pixels) required to show the anchored
/// desktop popover instead of the touch bottom sheet, so phones in landscape
/// keep the bottom sheet layout.
const double _kMinPopoverShortestSide = 500;

bool _shouldShowPopover(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return shouldUseDesktopLayout(context) &&
      size.shortestSide >= _kMinPopoverShortestSide;
}

/// Shows the emoji picker and resolves to the chosen [EmojiPick], or null if
/// dismissed. On desktop layouts it opens an anchored popover near [anchor]
/// (or the most recent pointer click, falling back to screen center for
/// keyboard opens such as Ctrl+E); on touch/compact layouts it opens a modal
/// bottom sheet. Pass [spaceId] to surface that space's custom emoji (and to
/// record recents); standard unicode emoji are always available. Pass
/// [allowSuperReaction] when picking a message reaction to show the
/// super-reaction toggle (seeded from [initialSuperReaction]).
Future<EmojiPick?> showAccordEmojiPicker(
  BuildContext context, {
  String? spaceId,
  Offset? anchor,
  bool allowSuperReaction = false,
  bool initialSuperReaction = false,
}) {
  if (!_shouldShowPopover(context)) {
    return showModalBottomSheet<EmojiPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EmojiPickerSheet(
        spaceId: spaceId,
        allowSuperReaction: allowSuperReaction,
        initialSuperReaction: initialSuperReaction,
      ),
    );
  }
  final size = MediaQuery.sizeOf(context);
  final effectiveAnchor =
      anchor ?? recentPointerAnchor() ?? size.center(Offset.zero);
  final colors = BonfireThemeExtension.of(context);
  return showGeneralDialog<EmojiPick>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close emoji picker',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, _) {
      final viewInsets = MediaQuery.viewInsetsOf(ctx);
      return Padding(
        padding: EdgeInsets.only(bottom: viewInsets.bottom),
        child: CustomSingleChildLayout(
          delegate: _EmojiPopoverLayout(effectiveAnchor),
          child: Material(
            key: const Key('emoji-picker-popover'),
            color: colors.background,
            elevation: 8,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: SizedBox.fromSize(
              size: _kPopoverSize,
              child: EmojiPickerPanel(
                spaceId: spaceId,
                autofocusSearch: !UniversalPlatform.isMobile,
                allowSuperReaction: allowSuperReaction,
                initialSuperReaction: initialSuperReaction,
                onPick: (pick) => Navigator.of(ctx).pop(pick),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

/// Places the panel above [anchor] with its right edge near the trigger (the
/// emoji button sits at the composer's right end), falling back to below it
/// when there is no room above, always clamped on screen.
class _EmojiPopoverLayout extends SingleChildLayoutDelegate {
  const _EmojiPopoverLayout(this.anchor);

  final Offset anchor;
  static const double _margin = 12;
  static const double _gap = 10;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW = math.max(0.0, constraints.maxWidth - 2 * _margin);
    final maxH = math.max(0.0, constraints.maxHeight - 2 * _margin);
    return BoxConstraints.loose(
      Size(
        math.min(_kPopoverSize.width, maxW),
        math.min(_kPopoverSize.height, maxH),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX = math.max(_margin, size.width - childSize.width - _margin);
    final maxY = math.max(_margin, size.height - childSize.height - _margin);
    final x = (anchor.dx + 20 - childSize.width).clamp(_margin, maxX);
    var y = anchor.dy - 24 - _gap - childSize.height;
    if (y < _margin) y = anchor.dy + 24 + _gap;
    y = y.clamp(_margin, maxY);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_EmojiPopoverLayout oldDelegate) =>
      anchor != oldDelegate.anchor;
}

/// The touch/compact layout: the panel in a keyboard- and safe-area-aware
/// modal bottom sheet with a drag handle.
class _EmojiPickerSheet extends StatelessWidget {
  const _EmojiPickerSheet({
    this.spaceId,
    this.allowSuperReaction = false,
    this.initialSuperReaction = false,
  });

  final String? spaceId;
  final bool allowSuperReaction;
  final bool initialSuperReaction;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final mq = MediaQuery.of(context);
    final maxAvailable = math.max(
      0.0,
      mq.size.height - mq.viewInsets.bottom - mq.padding.top,
    );
    final sheetHeight = math.min(mq.size.height * 0.65, maxAvailable);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        key: const Key('emoji-picker-sheet'),
        height: sheetHeight,
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.gray,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: EmojiPickerPanel(
                  spaceId: spaceId,
                  compact: true,
                  allowSuperReaction: allowSuperReaction,
                  initialSuperReaction: initialSuperReaction,
                  onPick: (pick) => Navigator.of(context).pop(pick),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Toggle pill in the reaction emoji picker that switches between standard and
/// super reactions.
class _SuperReactionToggle extends StatelessWidget {
  const _SuperReactionToggle({required this.active, required this.onToggle});

  final bool active;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final accent = superReactionColor(colors);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      toggled: active,
      label: 'Super reaction',
      child: Tooltip(
        message: active ? 'Super reaction on' : 'Toggle super reaction',
        child: Material(
          color: active ? accent.withValues(alpha: 0.22) : colors.darkGray,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onToggle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: active ? accent : Colors.transparent,
                  width: 1.5,
                ),
                boxShadow: active && !reducedMotion
                    ? [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.35),
                          blurRadius: 8,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_awesome,
                    size: 16,
                    color: active ? accent : colors.gray,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Super',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: active ? accent : colors.gray,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
