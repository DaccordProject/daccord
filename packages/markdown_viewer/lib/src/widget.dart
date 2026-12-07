import 'package:dart_markdown/dart_markdown.dart' as md;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'builders/builder.dart';
import 'definition.dart';
import 'renderer.dart';
import 'style.dart';

class MarkdownViewer extends StatefulWidget {
  const MarkdownViewer(
    this.data, {
    this.styleSheet,
    this.onTapLink,
    this.listItemMarkerBuilder,
    this.highlightBuilder,
    this.checkboxBuilder,
    this.imageBuilder,
    this.enableTaskList = false,
    this.enableSubscript = false,
    this.enableSuperscript = false,
    this.enableKbd = false,
    this.enableFootnote = false,
    this.enableAutolinkExtension = true,
    this.forceTightList = false,
    this.enableImageSize = false,
    this.elementBuilders = const [],
    this.syntaxExtensions = const [],
    this.nodesFilter,
    this.selectable,
    this.selectionColor,
    this.copyIconBuilder,
    this.contextMenuBuilder,
    this.onSelectionChanged,
    super.key,
  });

  final String data;
  final bool enableTaskList;
  final bool enableImageSize;
  final bool enableSubscript;
  final bool enableSuperscript;
  final bool enableKbd;
  final bool enableFootnote;
  final bool enableAutolinkExtension;
  final bool forceTightList;
  final MarkdownImageBuilder? imageBuilder;
  final MarkdownStyle? styleSheet;
  final MarkdownTapLinkCallback? onTapLink;
  final MarkdownListItemMarkerBuilder? listItemMarkerBuilder;
  final MarkdownCheckboxBuilder? checkboxBuilder;
  final MarkdownHighlightBuilder? highlightBuilder;
  final List<MarkdownElementBuilder> elementBuilders;
  final List<md.Syntax> syntaxExtensions;
  final Color? selectionColor;
  final bool? selectable;
  final CopyIconBuilder? copyIconBuilder;

  /// The menu a right-click / long-press on selectable text opens; the
  /// platform's text selection toolbar when null.
  final SelectableRegionContextMenuBuilder? contextMenuBuilder;

  /// Called when the selected content inside the viewer's [SelectionArea]
  /// changes.
  final ValueChanged<SelectedContent?>? onSelectionChanged;

  /// A function used to modify the parsed AST nodes.
  ///
  /// It is useful for example when need to check if the parsed result contains
  /// any text content:
  ///
  /// ```dart
  /// nodesFilter: (nodes) {
  ///   if (nodes.map((e) => e.textContent).join().isNotEmpty) {
  ///     return nodes;
  ///   }
  ///   return [
  ///     md.BlockElement(
  ///       'paragraph',
  ///       children: [md.Text.fromString('empty')],
  ///     )
  ///   ];
  /// }
  /// ```
  final List<md.Node> Function(List<md.Node> nodes)? nodesFilter;

  @override
  State<MarkdownViewer> createState() => _MarkdownViewerState();
}

class _MarkdownViewerState extends State<MarkdownViewer> {
  /// The parsed AST, kept across rebuilds. Parsing depends only on the input
  /// text, the syntax extensions and the parser flags — none of which change
  /// on the hover/selection rebuilds a message row goes through — so it is
  /// redone in [didUpdateWidget] only when one of those inputs does. Rendering
  /// (which needs the build context) still happens every build.
  late List<md.Node> _astNodes = _parse();

  @override
  void didUpdateWidget(MarkdownViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_parseInputsChanged(oldWidget)) _astNodes = _parse();
  }

  bool _parseInputsChanged(MarkdownViewer old) =>
      widget.data != old.data ||
      !identical(widget.syntaxExtensions, old.syntaxExtensions) ||
      widget.nodesFilter != old.nodesFilter ||
      widget.enableTaskList != old.enableTaskList ||
      widget.enableSubscript != old.enableSubscript ||
      widget.enableSuperscript != old.enableSuperscript ||
      widget.enableKbd != old.enableKbd ||
      widget.enableFootnote != old.enableFootnote ||
      widget.enableAutolinkExtension != old.enableAutolinkExtension ||
      widget.forceTightList != old.forceTightList;

  List<md.Node> _parse() {
    final markdown = md.Markdown(
      enableHtmlBlock: false,
      enableRawHtml: false,
      enableHighlight: true,
      enableStrikethrough: true,
      enableTaskList: widget.enableTaskList,
      enableSubscript: widget.enableSubscript,
      enableSuperscript: widget.enableSuperscript,
      enableKbd: widget.enableKbd,
      enableFootnote: widget.enableFootnote,
      enableAutolinkExtension: widget.enableAutolinkExtension,
      forceTightList: widget.forceTightList,
      extensions: widget.syntaxExtensions,
    );
    try {
      var nodes = markdown.parse(widget.data);
      final filter = widget.nodesFilter;
      if (filter != null) nodes = filter(nodes);
      return nodes;
    } catch (_) {
      // Render the entire text as a paragraph if parse fails.
      final textNode = md.Text.fromString(widget.data);
      return [
        md.BlockElement(
          'paragraph',
          start: textNode.start,
          end: textNode.end,
          children: [textNode],
        ),
      ];
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.selectable == false) {
      return _buildMarkdown();
    } else {
      return SelectionArea(
        onSelectionChanged: widget.onSelectionChanged,
        contextMenuBuilder:
            widget.contextMenuBuilder ??
            (context, state) => AdaptiveTextSelectionToolbar.selectableRegion(
              selectableRegionState: state,
            ),
        child: Builder(
          builder: (context) => _buildMarkdown(
            selectionRegistrar: SelectionContainer.maybeOf(context),
          ),
        ),
      );
    }
  }

  Widget _buildMarkdown({SelectionRegistrar? selectionRegistrar}) {
    final renderer = MarkdownRenderer(
      context: context,
      styleSheet: widget.styleSheet ?? const MarkdownStyle(),
      onTapLink: widget.onTapLink,
      enableImageSize: widget.enableImageSize,
      imageBuilder: widget.imageBuilder,
      listItemMarkerBuilder: widget.listItemMarkerBuilder,
      checkboxBuilder: widget.checkboxBuilder,
      highlightBuilder: widget.highlightBuilder,
      elementBuilders: widget.elementBuilders,
      selectionColor: widget.selectionColor ?? const Color(0x4a006ff8),
      selectionRegistrar: selectionRegistrar,
      copyIconBuilder: widget.copyIconBuilder,
    );

    final children = renderer.render(_astNodes);

    Widget markdownWidget;
    if (children.length > 1) {
      markdownWidget = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    } else if (children.length == 1) {
      markdownWidget = children.single;
    } else {
      markdownWidget = const SizedBox.shrink();
    }

    return markdownWidget;
  }
}
