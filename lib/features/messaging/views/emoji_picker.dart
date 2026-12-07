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

/// The user's selection from the emoji picker. [id] is null for built-in
/// unicode emoji (where [char] is the character to insert/react with — with
/// the chosen skin tone applied); for a custom space emoji [id] is set,
/// [char] is empty, and [imageUrl] points at the rendered glyph.
class EmojiPick {
  const EmojiPick({required this.name, this.char = '', this.id, this.imageUrl});

  final String name;
  final String char;
  final String? id;
  final String? imageUrl;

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
/// record recents); standard unicode emoji are always available.
Future<EmojiPick?> showAccordEmojiPicker(
  BuildContext context, {
  String? spaceId,
  Offset? anchor,
}) {
  if (!_shouldShowPopover(context)) {
    return showModalBottomSheet<EmojiPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EmojiPickerSheet(spaceId: spaceId),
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
  const _EmojiPickerSheet({this.spaceId});

  final String? spaceId;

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
