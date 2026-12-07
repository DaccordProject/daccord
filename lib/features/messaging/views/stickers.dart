import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/messaging/controllers/space_stickers.dart';
import 'package:bonfire/features/messaging/views/message_media_gate.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:bonfire/shared/utils/external_url.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/responsive_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/text_prompt_dialog.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Maximum custom stickers permitted per space.
const int kMaxSpaceStickers = 60;

const Set<String> _allowedStickerExtensions = {'png', 'gif', 'webp'};

/// Resolves a sticker's image URL under the message-media policy.
///
/// Returns `null` for deleted stickers (`image == null` / empty) or unsafe/local
/// URI schemes. Relative CDN paths resolve against [cdnUrl].
String? stickerUrl(AccordSticker sticker, String? cdnUrl) {
  final image = sticker.image?.trim();
  if (image == null || image.isEmpty) return null;
  final decision = classifyMessageMediaUrl(image, trustedBaseUrl: cdnUrl);
  if (decision.disposition == MessageMediaUrlDisposition.blocked) {
    return null;
  }
  return decision.uri?.toString();
}

/// Whether reduced motion is active via either the platform accessibility
/// setting or the in-app preference.
bool _isReducedMotion(BuildContext context, WidgetRef ref) {
  if (MediaQuery.disableAnimationsOf(context)) return true;
  try {
    return ref.watch(
      settingsControllerProvider.select((s) => s.reducedMotion),
    );
  } catch (_) {
    return false;
  }
}

/// Renders a sticker image through [MessageMediaGate] while honoring
/// reduced-motion preferences (freezing animated GIF/WebP stickers on their
/// first frame and skipping fade transitions).
class _StickerImage extends ConsumerWidget {
  const _StickerImage({
    required this.sticker,
    required this.fallback,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.allowExternalConsent = false,
    this.imageBuilder,
  });

  final AccordSticker sticker;
  final Widget fallback;
  final double? width;
  final double? height;
  final Alignment alignment;
  final bool allowExternalConsent;
  final Widget Function(BuildContext context, String url, bool reducedMotion)?
  imageBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cdnUrl = ref.watchCdnUrl();
    final reducedMotion = _isReducedMotion(context, ref);
    final raw = sticker.image?.trim();
    if (raw == null || raw.isEmpty) return fallback;

    return MessageMediaGate(
      source: raw,
      trustedBaseUrl: cdnUrl,
      allowExternalConsent: allowExternalConsent,
      blockedPlaceholder: fallback,
      builder: (context, safeUrl) {
        Widget buildImage(BuildContext imageContext) => imageBuilder != null
            ? imageBuilder!(imageContext, safeUrl, reducedMotion)
            : CachedNetworkImage(
                imageUrl: safeUrl,
                width: width,
                height: height,
                fit: BoxFit.contain,
                alignment: alignment,
                fadeInDuration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                fadeOutDuration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                errorWidget: (_, _, _) => fallback,
              );
        if (!reducedMotion || MediaQuery.disableAnimationsOf(context)) {
          return buildImage(context);
        }
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: Builder(builder: buildImage),
        );
      },
    );
  }
}

class _DeletedStickerLabel extends StatelessWidget {
  const _DeletedStickerLabel({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Text('🏷️ $name', style: TextStyle(color: colors.gray));
  }
}

/// A sticker rendered inside a message row: up to 160 px, gated by
/// [MessageMediaGate], respecting reduced-motion settings, or showing its name
/// when deleted or blocked.
class MessageSticker extends StatelessWidget {
  const MessageSticker({super.key, required this.sticker, this.imageBuilder});

  final AccordSticker sticker;

  /// Optional override for rendering a gated URL in widget tests.
  @visibleForTesting
  final Widget Function(BuildContext context, String url, bool reducedMotion)?
  imageBuilder;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: ValueKey('message-sticker-${sticker.id}'),
      padding: const EdgeInsets.only(top: 4),
      child: Tooltip(
        message: sticker.name,
        child: _StickerImage(
          sticker: sticker,
          width: 160,
          height: 160,
          alignment: Alignment.centerLeft,
          allowExternalConsent: true,
          fallback: _DeletedStickerLabel(name: sticker.name),
          imageBuilder: imageBuilder,
        ),
      ),
    );
  }
}

/// Whether at least one space on the active server has custom stickers loaded.
///
/// Watches every space's [spaceStickersControllerProvider] without
/// short-circuiting so each space's sticker cache stays warm and reactive to
/// gateway `sticker.*` updates, and returns `false` while loading or when no
/// space has stickers.
bool watchHasAvailableStickers(WidgetRef ref) {
  final spaces = ref.watch(spacesControllerProvider);
  if (spaces == null || spaces.isEmpty) return false;
  final serverKey = ref.watchActiveServerKey() ?? '';
  var hasAny = false;
  for (final space in spaces) {
    final stickers = ref.watch(
      spaceStickersControllerProvider(serverKey, space.id),
    );
    if (stickers != null && stickers.isNotEmpty) {
      hasAny = true;
    }
  }
  return hasAny;
}

/// Picks a sticker from the spaces the user belongs to, [spaceId]'s first.
///
/// Opens an anchored popover on desktop layouts (`shouldUseDesktopLayout`) and
/// a responsive modal bottom sheet on mobile/narrow layouts.
Future<AccordSticker?> showStickerPicker(
  BuildContext context, {
  required String spaceId,
  Rect? anchorRect,
  @visibleForTesting bool? desktopLayoutOverride,
}) {
  final isDesktop = desktopLayoutOverride ?? shouldUseDesktopLayout(context);
  final reducedMotion = MediaQuery.disableAnimationsOf(context);
  if (isDesktop) {
    return showGeneralDialog<AccordSticker>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: anchorRect != null ? Colors.transparent : Colors.black54,
      transitionDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 140),
      pageBuilder: (_, _, _) =>
          StickerPickerPopover(spaceId: spaceId, anchorRect: anchorRect),
      transitionBuilder: (_, animation, _, child) {
        if (reducedMotion) return child;
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
      },
    );
  }
  return showModalBottomSheet<AccordSticker>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: reducedMotion ? AnimationStyle.noAnimation : null,
    builder: (_) => StickerPickerSheet(spaceId: spaceId),
  );
}

/// Desktop popover presentation for the sticker picker. Anchors above
/// [anchorRect] when provided, clamped to the viewport, or centers otherwise.
class StickerPickerPopover extends StatelessWidget {
  const StickerPickerPopover({
    super.key,
    required this.spaceId,
    this.anchorRect,
  });

  final String spaceId;
  final Rect? anchorRect;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final media = MediaQuery.of(context);
    const margin = 12.0;
    final availableWidth = (media.size.width - margin * 2).clamp(240.0, 440.0);
    final availableHeight =
        (media.size.height - media.padding.vertical - margin * 2).clamp(
          220.0,
          440.0,
        );

    final card = Material(
      key: const Key('sticker-picker-popover'),
      color: colors.foreground,
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: _StickerPickerBody(spaceId: spaceId),
    );

    final anchor = anchorRect;
    if (anchor == null) {
      return SafeArea(
        child: Center(
          child: SizedBox(
            width: availableWidth,
            height: availableHeight,
            child: card,
          ),
        ),
      );
    }

    final maxLeft = (media.size.width - availableWidth - margin).clamp(
      margin,
      double.infinity,
    );
    final left = (anchor.right - availableWidth).clamp(margin, maxLeft);
    final minTop = media.padding.top + margin;
    final maxTop =
        (media.size.height - media.padding.bottom - availableHeight - margin)
            .clamp(minTop, double.infinity);
    final aboveTop = anchor.top - availableHeight - 8;
    final top = aboveTop >= minTop
        ? aboveTop
        : (anchor.bottom + 8).clamp(minTop, maxTop);

    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          width: availableWidth,
          height: availableHeight,
          child: card,
        ),
      ],
    );
  }
}

/// Mobile modal bottom-sheet presentation for the sticker picker.
class StickerPickerSheet extends StatelessWidget {
  const StickerPickerSheet({super.key, required this.spaceId});

  final String spaceId;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final media = MediaQuery.of(context);
    final maxAllowed =
        (media.size.height - media.viewInsets.bottom - media.padding.top - 16)
            .clamp(160.0, 520.0);
    final minHeight = maxAllowed < 260.0 ? maxAllowed : 260.0;
    final sheetHeight = (media.size.height * 0.55).clamp(minHeight, maxAllowed);

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Container(
          key: const Key('sticker-picker-sheet'),
          height: sheetHeight,
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          clipBehavior: Clip.antiAlias,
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
              const SizedBox(height: 4),
              Expanded(child: _StickerPickerBody(spaceId: spaceId)),
            ],
          ),
        ),
      ),
    );
  }
}

class _StickerPickerBody extends ConsumerStatefulWidget {
  const _StickerPickerBody({required this.spaceId});

  final String spaceId;

  @override
  ConsumerState<_StickerPickerBody> createState() => _StickerPickerBodyState();
}

class _StickerPickerBodyState extends ConsumerState<_StickerPickerBody> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final reducedMotion = _isReducedMotion(context, ref);
    final serverKey = ref.watchActiveServerKey() ?? '';
    final allSpaces = [...?ref.watch(spacesControllerProvider)]
      ..sort((a, b) {
        if (a.id == widget.spaceId) return -1;
        if (b.id == widget.spaceId) return 1;
        return 0;
      });
    final spaces = <AccordSpace>[];
    var anyLoading = false;
    for (final space in allSpaces) {
      final stickers = ref.watch(
        spaceStickersControllerProvider(serverKey, space.id),
      );
      if (stickers == null) {
        anyLoading = true;
      } else if (stickers.isNotEmpty) {
        spaces.add(space);
      }
    }
    if (spaces.isEmpty) {
      if (anyLoading) return const LoadingView();
      return Center(
        child: Text(
          'No stickers available.',
          style: TextStyle(color: colors.gray),
        ),
      );
    }

    return DefaultTabController(
      key: ValueKey(spaces.map((s) => s.id).join('\n')),
      length: spaces.length,
      animationDuration: reducedMotion ? Duration.zero : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const Key('sticker-search'),
              controller: _searchController,
              autofocus: false,
              style: Theme.of(context).textTheme.bodyMedium,
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: colors.darkGray,
                prefixIcon: Icon(Icons.search, size: 18, color: colors.gray),
                hintText: 'Search stickers',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final space in spaces) Tab(text: space.name)],
          ),
          Expanded(
            child: TabBarView(
              children: [
                for (final space in spaces)
                  _StickerGrid(spaceId: space.id, query: _query),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StickerGrid extends ConsumerWidget {
  const _StickerGrid({required this.spaceId, required this.query});

  final String spaceId;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final stickers = ref.watch(
      spaceStickersControllerProvider(
        ref.watchActiveServerKey() ?? '',
        spaceId,
      ),
    );
    if (stickers == null) return const LoadingView();
    if (stickers.isEmpty) {
      return Center(
        child: Text(
          'No stickers in this space yet.',
          style: TextStyle(color: colors.gray),
        ),
      );
    }
    final filtered = query.isEmpty
        ? stickers
        : [
            for (final s in stickers)
              if (s.name.toLowerCase().contains(query) ||
                  (s.tags?.toLowerCase().contains(query) ?? false))
                s,
          ];
    if (filtered.isEmpty) {
      return Center(
        child: Text(
          'No stickers match "$query".',
          style: TextStyle(color: colors.gray),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 96,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1,
      ),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final sticker = filtered[index];
        return Tooltip(
          message: sticker.name,
          child: InkWell(
            key: ValueKey('sticker-${sticker.id}'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.of(context).pop(sticker),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: _StickerImage(
                sticker: sticker,
                allowExternalConsent: false,
                fallback: Center(
                  child: Text(
                    sticker.name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Opens the custom-sticker management dialog for [spaceId]. Gated on
/// `manage_emojis` or `manage_space` at the call site (Space Settings).
Future<void> showStickerManagement(
  BuildContext context, {
  required String spaceId,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => StickerManagementDialog(spaceId: spaceId),
  );
}

class StickerManagementDialog extends ConsumerStatefulWidget {
  const StickerManagementDialog({super.key, required this.spaceId});

  final String spaceId;

  @override
  ConsumerState<StickerManagementDialog> createState() =>
      _StickerManagementDialogState();
}

class _StickerManagementDialogState
    extends ConsumerState<StickerManagementDialog> {
  bool _busy = false;
  String? _error;

  SpaceStickersController get _controller => ref.read(
    spaceStickersControllerProvider(
      ref.readActiveServerKey() ?? '',
      widget.spaceId,
    ).notifier,
  );

  Future<void> _run(
    Future<RestResult> Function(AccordClient client) action,
    String failure,
    void Function(Object? data) onDone,
  ) async {
    final client = ref.accordClient;
    if (client == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    RestResult? result;
    String? thrownError;
    try {
      result = await action(client);
    } catch (e) {
      debugPrint('Sticker management action failed: $e');
      thrownError = '$failure: $e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result == null) {
        _error = thrownError ?? failure;
      } else if (!result.ok) {
        _error = result.errorMessageOr(failure);
      }
    });
    if (result != null && result.ok) onDone(result.data);
  }

  Future<void> _upload() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'gif', 'webp'],
        withData: true,
      );
    } catch (e) {
      debugPrint('Sticker file picker failed: $e');
      if (mounted) {
        setState(() => _error = "Couldn't open the file picker: $e");
      }
      return;
    }
    final file = picked?.files.firstOrNull;
    if (file?.bytes == null || !mounted) return;
    final dot = file!.name.lastIndexOf('.');
    final ext = dot >= 0 ? file.name.substring(dot + 1).toLowerCase() : '';
    if (!_allowedStickerExtensions.contains(ext)) {
      setState(() => _error = 'Only PNG, GIF, or WebP images are supported.');
      return;
    }
    final stem = dot >= 0 ? file.name.substring(0, dot) : file.name;
    final base = stem.replaceAll(RegExp(r'[_-]+'), ' ').trim();
    final name = base.length >= 2 ? base : 'Sticker';
    await _run(
      (client) => client.stickers.create(
        widget.spaceId,
        name: name.length > 30 ? name.substring(0, 30) : name,
        image: AccordCDN.buildDataUri(file.bytes!, file.name),
      ),
      'Could not upload the sticker',
      (data) {
        if (data is AccordSticker) _controller.upsert(data);
      },
    );
  }

  Future<void> _rename(AccordSticker sticker) async {
    final name = (await showTextPromptDialog(
      context,
      title: 'Rename sticker',
      label: 'Name',
      helperText: '2–30 characters',
      initial: sticker.name,
    ))?.trim();
    if (name == null || name == sticker.name || !mounted) return;
    if (name.length < 2 || name.length > 30) {
      setState(() => _error = 'Name must be 2–30 characters.');
      return;
    }
    await _run(
      (client) =>
          client.stickers.update(widget.spaceId, sticker.id, name: name),
      'Could not rename the sticker',
      (data) {
        if (data is AccordSticker) _controller.upsert(data);
      },
    );
  }

  Future<void> _delete(AccordSticker sticker) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${sticker.name}?',
      message: 'Messages that used it will show its name instead.',
      confirmLabel: 'Delete',
      danger: true,
    );
    if (ok != true || !mounted) return;
    await _run(
      (client) => client.stickers.delete(widget.spaceId, sticker.id),
      'Could not delete the sticker',
      (_) => _controller.remove(sticker.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final stickers = ref.watch(
      spaceStickersControllerProvider(
        ref.watchActiveServerKey() ?? '',
        widget.spaceId,
      ),
    );
    final atLimit = stickers != null && stickers.length >= kMaxSpaceStickers;

    return Dialog(
      child: ConstrainedBox(
        constraints: dialogConstraints(context, maxWidth: 480, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.sticky_note_2_outlined,
                    size: 18,
                    color: colors.dirtyWhite,
                  ),
                  const SizedBox(width: 8),
                  Text('Stickers', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              Text(
                stickers == null
                    ? 'PNG, GIF or WebP, up to $kMaxSpaceStickers per space.'
                    : '${stickers.length}/$kMaxSpaceStickers · PNG, GIF or WebP.',
                style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('sticker-upload'),
                onPressed: _busy || atLimit ? null : _upload,
                icon: const Icon(Icons.upload, size: 18),
                label: Text(atLimit ? 'Sticker limit reached' : 'Upload sticker'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                InlineError(_error!, centered: false),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: stickers == null
                    ? const LoadingView()
                    : stickers.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No stickers yet.')),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: stickers.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, index) {
                          final sticker = stickers[index];
                          return ListTile(
                            key: ValueKey('manage-sticker-${sticker.id}'),
                            leading: SizedBox(
                              width: 40,
                              height: 40,
                              child: _StickerImage(
                                sticker: sticker,
                                width: 40,
                                height: 40,
                                allowExternalConsent: false,
                                fallback: const Icon(Icons.image_outlined),
                              ),
                            ),
                            title: Text(sticker.name),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: ValueKey('rename-sticker-${sticker.id}'),
                                  tooltip: 'Rename',
                                  onPressed: _busy
                                      ? null
                                      : () => _rename(sticker),
                                  icon: const Icon(Icons.edit, size: 18),
                                ),
                                IconButton(
                                  key: ValueKey('delete-sticker-${sticker.id}'),
                                  tooltip: 'Delete',
                                  onPressed: _busy
                                      ? null
                                      : () => _delete(sticker),
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: colors.red,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
