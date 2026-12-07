import 'dart:async';

import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/shared/components/dialog_title_bar.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:universal_platform/universal_platform.dart';

/// Shows a desktop screen/window source picker (Screen and Window tabs with
/// live thumbnails). Returns the chosen source, or null if cancelled.
///
/// Not LiveKit's bundled `ScreenSelectDialog`: it calls `setState` from
/// flutter_webrtc's thumbnail stream without a `mounted` guard or cancelling on
/// dispose, so a late thumbnail throws "setState() called after dispose()".
Future<rtc.DesktopCapturerSource?> showScreenShareSourcePicker(
  BuildContext context,
) {
  return showDialog<rtc.DesktopCapturerSource>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _ScreenShareSourceDialog(),
  );
}

/// Prompts for screen-share resolution (480p–4K), frame rate (15/30/60), and
/// (where supported, e.g. desktop browsers) shared tab/screen audio before
/// invoking the platform's native capture prompt. Returns true if the user
/// confirmed sharing.
Future<bool> showScreenShareQualityPicker(BuildContext context) async {
  if (shouldUseDesktopLayout(context)) {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const _ScreenShareQualityDialog(),
    );
    return confirmed ?? false;
  }
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: BonfireThemeExtension.of(context).foreground,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => const _ScreenShareQualitySheet(),
  );
  return confirmed ?? false;
}

/// Starts or stops screen sharing for the current voice session.
///
/// On desktop, starting first prompts the user to pick a screen or window
/// alongside stream quality; cancelling the picker aborts without sharing. On
/// web/mobile, prompts for stream quality (and browser audio where supported)
/// before handing off to the platform's own capture prompt.
Future<void> toggleScreenShareWithPicker(
  BuildContext context,
  WidgetRef ref,
) async {
  final notifier = ref.read(voiceControllerProvider.notifier);
  final sharing = ref.read(voiceControllerProvider).selfStream;

  if (sharing) {
    await notifier.toggleScreenShare();
    return;
  }

  if (UniversalPlatform.isDesktop) {
    final source = await showScreenShareSourcePicker(context);
    if (source == null) return; // cancelled
    await notifier.toggleScreenShare(sourceId: source.id);
  } else {
    final confirmed = await showScreenShareQualityPicker(context);
    if (!confirmed) return; // cancelled
    await notifier.toggleScreenShare();
  }
}

class _ScreenShareSourceDialog extends StatefulWidget {
  const _ScreenShareSourceDialog();

  @override
  State<_ScreenShareSourceDialog> createState() =>
      _ScreenShareSourceDialogState();
}

class _ScreenShareSourceDialogState extends State<_ScreenShareSourceDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(_onTabChanged);

  final List<StreamSubscription<rtc.DesktopCapturerSource>> _subscriptions = [];
  final Map<String, rtc.DesktopCapturerSource> _sources = {};

  rtc.SourceType _sourceType = rtc.SourceType.Screen;
  rtc.DesktopCapturerSource? _selectedSource;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();

    _subscriptions.add(
      rtc.desktopCapturer.onAdded.stream.listen((source) {
        if (!mounted) return;
        setState(() => _sources[source.id] = source);
      }),
    );
    _subscriptions.add(
      rtc.desktopCapturer.onRemoved.stream.listen((source) {
        if (!mounted) return;
        setState(() => _sources.remove(source.id));
      }),
    );
    _subscriptions.add(
      rtc.desktopCapturer.onThumbnailChanged.stream.listen((_) {
        if (!mounted) return;
        setState(() {});
      }),
    );

    _loadSources();
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _refreshTimer?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    final type = _tabs.index == 0
        ? rtc.SourceType.Screen
        : rtc.SourceType.Window;
    if (type == _sourceType) return;
    _sourceType = type;
    _loadSources();
  }

  Future<void> _loadSources() async {
    try {
      final sources = await rtc.desktopCapturer.getSources(
        types: [_sourceType],
      );
      if (!mounted) return;
      setState(() {
        _sources
          ..clear()
          ..addEntries(sources.map((s) => MapEntry(s.id, s)));
      });
      _refreshTimer?.cancel();
      _refreshTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        unawaited(rtc.desktopCapturer.updateSources(types: [_sourceType]));
      });
    } catch (_) {
      // Enumeration can fail transiently (e.g. permissions not yet granted);
      // the periodic refresh and add/remove streams will recover.
    }
  }

  void _confirm() => Navigator.of(context).pop(_selectedSource);
  void _cancel() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final sources = _sources.values
        .where((s) => s.type == _sourceType)
        .toList(growable: false);

    return Dialog(
      backgroundColor: colors.foreground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 600),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: DialogTitleBar(
                'Choose what to share',
                icon: Icons.screen_share_outlined,
              ),
            ),
            TabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: 'Entire Screen'),
                Tab(text: 'Window'),
              ],
            ),
            Flexible(
              child: sources.isEmpty
                  ? Center(
                      child: Text(
                        'No sources available',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.gray,
                        ),
                      ),
                    )
                  : GridView.count(
                      padding: const EdgeInsets.all(16),
                      crossAxisCount: !shouldUseDesktopLayout(context)
                          ? 2
                          : (_sourceType == rtc.SourceType.Screen ? 2 : 3),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 1.4,
                      children: [
                        for (final source in sources)
                          _SourceTile(
                            source: source,
                            selected: _selectedSource?.id == source.id,
                            colors: colors,
                            onTap: () =>
                                setState(() => _selectedSource = source),
                          ),
                      ],
                    ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: ShareQualityRow(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: _cancel, child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _selectedSource == null ? null : _confirm,
                    child: const Text('Share'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.source,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final rtc.DesktopCapturerSource source;
  final bool selected;
  final BonfireThemeExtension colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final thumbnail = source.thumbnail;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            width: 2,
            color: selected ? colors.primary : Colors.transparent,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: thumbnail != null && thumbnail.isNotEmpty
                  ? Image.memory(
                      thumbnail,
                      gaplessPlayback: true,
                      fit: BoxFit.contain,
                    )
                  : const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              source.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: selected ? colors.dirtyWhite : colors.gray,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScreenShareQualityDialog extends StatelessWidget {
  const _ScreenShareQualityDialog();

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Dialog(
      backgroundColor: colors.foreground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const DialogTitleBar(
                'Screen share quality',
                icon: Icons.screen_share_outlined,
              ),
              const SizedBox(height: 12),
              const ShareQualityRow(),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Share'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScreenShareQualitySheet extends StatelessWidget {
  const _ScreenShareQualitySheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const DialogTitleBar(
              'Screen share quality',
              icon: Icons.screen_share_outlined,
            ),
            const SizedBox(height: 12),
            const ShareQualityRow(),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Share'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Stream quality picked right before sharing: resolution (480p–4K), frame
/// rate (15/30/60), and — where supported (desktop browsers) — shared tab or
/// screen audio. Updates [SettingsController] directly so it stays in sync
/// with Voice & Video settings.
class ShareQualityRow extends ConsumerWidget {
  const ShareQualityRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final colors = BonfireThemeExtension.of(context);
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: colors.gray);
    final desktop = shouldUseDesktopLayout(context);

    final qualityButton = SegmentedButton<int>(
      key: const Key('share-quality'),
      showSelectedIcon: false,
      segments: [
        for (
          var i = 0;
          i < AccordSettings.screenShareResolutionLabels.length;
          i++
        )
          ButtonSegment(
            value: i,
            label: Text(
              AccordSettings.screenShareResolutionLabels[i].split(' ').first,
            ),
          ),
      ],
      selected: {settings.screenShareResolution},
      onSelectionChanged: (v) => controller.setScreenShareResolution(v.first),
    );

    final fpsButton = SegmentedButton<int>(
      key: const Key('share-fps'),
      showSelectedIcon: false,
      segments: [
        for (final fps in AccordSettings.screenShareFpsOptions)
          ButtonSegment(value: fps, label: Text('$fps')),
      ],
      selected: {settings.screenShareFps},
      onSelectionChanged: (v) => controller.setScreenShareFps(v.first),
    );

    final audioToggle = canShareScreenAudio
        ? SwitchListTile(
            key: const Key('share-audio-switch'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Share audio'),
            subtitle: Text(
              'Include sound from the shared browser tab or screen when '
              'offered by the browser.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.gray),
            ),
            value: settings.screenShareAudio,
            onChanged: controller.setScreenShareAudio,
          )
        : null;

    if (!desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('QUALITY', style: labelStyle),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: qualityButton,
          ),
          const SizedBox(height: 12),
          Text('FRAME RATE', style: labelStyle),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: fpsButton),
          if (audioToggle != null) ...[
            const SizedBox(height: 8),
            audioToggle,
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('QUALITY', style: labelStyle),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: qualityButton,
            ),
            Text('FRAME RATE', style: labelStyle),
            fpsButton,
          ],
        ),
        if (audioToggle != null) ...[
          const SizedBox(height: 8),
          audioToggle,
        ],
      ],
    );
  }
}
