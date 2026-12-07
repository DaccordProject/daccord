import 'package:bonfire/features/messaging/views/message_media_gate.dart';
import 'package:bonfire/shared/utils/external_url.dart';
import 'package:bonfire/shared/utils/in_app_links.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/style/markdown/stylesheet.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dart_markdown/dart_markdown.dart' as md;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_prism/flutter_prism.dart';
import 'package:markdown_viewer/markdown_viewer.dart';

/// Renders Accord message content as markdown, reusing Bonfire's
/// `markdown_viewer` stack (stylesheet + Prism code highlighting + external
/// link launching).
///
/// Callers that render inside a space (see `AccordMessageContent`) inject
/// [syntaxExtensions] + [elementBuilders] for Accord's inline tokens — `@user`
/// / `@role` / `@everyone` / `#channel` chips, custom `:emoji:`, `||spoiler||`
/// and `__underline__` — so those render *alongside* standard markdown rather
/// than replacing it. Callers without that context (e.g. embeds) pass nothing.
class AccordMarkdownBox extends StatefulWidget {
  const AccordMarkdownBox({
    super.key,
    required this.content,
    this.trustedMediaBaseUrl,
    this.syntaxExtensions = const [],
    this.elementBuilders = const [],
  });

  final String content;
  final String? trustedMediaBaseUrl;
  final List<md.Syntax> syntaxExtensions;
  final List<MarkdownElementBuilder> elementBuilders;

  @override
  State<AccordMarkdownBox> createState() => _AccordMarkdownBoxState();
}

class _AccordMarkdownBoxState extends State<AccordMarkdownBox> {
  String? _selectedText;

  @override
  void didUpdateWidget(AccordMarkdownBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _selectedText = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final menuScope = MessageTextMenuScope.maybeOf(context);
    return MarkdownViewer(
      widget.content,
      enableTaskList: true,
      enableSuperscript: false,
      enableSubscript: false,
      enableFootnote: false,
      enableImageSize: false,
      selectable: shouldUseDesktopLayout(context),
      onSelectionChanged: menuScope == null
          ? null
          : (selected) => _selectedText = selected?.plainText,
      contextMenuBuilder: menuScope == null
          ? null
          : MessageTextMenuScope.builderFor(
              menuScope,
              selectedText: () => _selectedText,
            ),
      enableKbd: false,
      syntaxExtensions: widget.syntaxExtensions,
      elementBuilders: widget.elementBuilders,
      styleSheet: getMarkdownStyleSheet(context),
      imageBuilder: (uri, info) => MessageMediaGate(
        source: uri.toString(),
        trustedBaseUrl: widget.trustedMediaBaseUrl,
        blockedPlaceholder: Text(info.description ?? ''),
        builder: (_, url) => CachedNetworkImage(
          imageUrl: url,
          width: info.width,
          height: info.height,
          errorWidget: (_, _, _) => Text(info.description ?? ''),
        ),
      ),
      highlightBuilder: (text, language, infoString) {
        final prism = Prism(style: getMarkdownPrismStyle(context));
        try {
          return prism.render(text, language ?? 'plain');
        } catch (e) {
          debugPrint('AccordMarkdownBox: highlightBuilder error: $e');
          return <TextSpan>[TextSpan(text: text)];
        }
      },
      onTapLink: (href, title) async {
        if (href == null) return;
        // Message and channel daccord://navigate links open directly in the app.
        if (InAppLinks.open(href)) return;
        await openExternalUrl(context, href);
      },
    );
  }
}

/// Opens a message's own context menu when its text is right-clicked (or
/// long-pressed in selectable desktop/landscape layouts), instead of Flutter's
/// bare Copy / Select all toolbar. [onContextMenu] receives the anchor position
/// and, when text is selected, a callback that copies that selection.
class MessageTextMenuScope extends InheritedWidget {
  const MessageTextMenuScope({
    super.key,
    required this.onContextMenu,
    required super.child,
  });

  final void Function(Offset position, VoidCallback? copySelection)
  onContextMenu;

  static bool _opening = false;

  static MessageTextMenuScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MessageTextMenuScope>();

  /// Builds a [SelectableRegionContextMenuBuilder] that suppresses Flutter's
  /// text selection toolbar and opens [scope]'s message menu instead.
  ///
  /// When [selectedText] provides a non-empty snapshot, that text is copied
  /// directly so opening the popup route (which steals focus from
  /// [SelectableRegion] and clears its live selection while the app is resumed)
  /// cannot make "Copy selection" a no-op.
  static SelectableRegionContextMenuBuilder builderFor(
    MessageTextMenuScope scope, {
    String? Function()? selectedText,
  }) {
    return (context, state) {
      // The toolbar can be built more than once for one right-click; open the
      // menu once.
      if (!_opening) {
        _opening = true;
        final copyAction = state.contextMenuButtonItems
            .where((item) => item.type == ContextMenuButtonType.copy)
            .firstOrNull
            ?.onPressed;
        final anchor = state.contextMenuAnchors.primaryAnchor;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _opening = false;
          if (!state.mounted) return;
          final snapshot = selectedText?.call();
          final VoidCallback? copySelection = copyAction == null
              ? null
              : (snapshot != null && snapshot.isNotEmpty
                    ? () => Clipboard.setData(ClipboardData(text: snapshot))
                    : copyAction);
          state.hideToolbar();
          scope.onContextMenu(anchor, copySelection);
        });
      }
      return const SizedBox.shrink();
    };
  }

  static SelectableRegionContextMenuBuilder? builderOf(BuildContext context) {
    final scope = maybeOf(context);
    if (scope == null) return null;
    return builderFor(scope);
  }

  @override
  bool updateShouldNotify(MessageTextMenuScope oldWidget) =>
      oldWidget.onContextMenu != onContextMenu;
}
