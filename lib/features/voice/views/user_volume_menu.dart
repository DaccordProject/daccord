import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Highest per-user or per-stream volume the slider offers here. The web plays
/// remote audio through an `HTMLAudioElement`, which cannot amplify past 100 %.
int get maxUserVolumeSlider => effectiveMaxRemoteVolumePercent;

/// Opens the local volume controls for [userId] on [serverKey]: an anchored
/// menu at [globalPosition] on desktop layouts, or a bottom sheet otherwise
/// (long-press / mobile touch controls). With [stream] (a screen-share tile),
/// the controls adjust their stream audio independently of their voice. Changes
/// apply live and only affect what we hear.
Future<void> showUserVolumeMenu(
  BuildContext context, {
  required String serverKey,
  required String userId,
  required String name,
  Offset? globalPosition,
  bool stream = false,
}) {
  final panel = UserVolumePanel(
    serverKey: serverKey,
    userId: userId,
    name: name,
    stream: stream,
  );
  if (shouldUseDesktopLayout(context) && globalPosition != null) {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return Future.value();
    return showMenu<int>(
      context: context,
      color: BonfireThemeExtension.of(context).foreground,
      position: RelativeRect.fromRect(
        globalPosition & const Size(40, 40),
        Offset.zero & overlay.size,
      ),
      items: [_PanelMenuEntry(child: panel)],
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    builder: (_) => SafeArea(child: panel),
  );
}

/// Hosts the interactive [UserVolumePanel] inside a popup menu, which
/// otherwise only offers selectable rows.
class _PanelMenuEntry extends PopupMenuEntry<int> {
  const _PanelMenuEntry({required this.child});

  final Widget child;

  @override
  double get height => 200;

  @override
  bool represents(int? value) => false;

  @override
  State<_PanelMenuEntry> createState() => _PanelMenuEntryState();
}

class _PanelMenuEntryState extends State<_PanelMenuEntry> {
  @override
  Widget build(BuildContext context) =>
      SizedBox(width: 280, child: widget.child);
}

/// Slider, local mute toggle, and reset for one participant's voice or
/// screen-share audio volume.
class UserVolumePanel extends ConsumerWidget {
  const UserVolumePanel({
    super.key,
    required this.serverKey,
    required this.userId,
    required this.name,
    this.stream = false,
  });

  final String serverKey;
  final String userId;
  final String name;

  /// Adjusts their screen-share audio rather than their microphone audio.
  final bool stream;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = stream ? streamVolumeId(userId) : userId;
    final volume = ref.watch(
      settingsControllerProvider.select((s) => s.userVolume(serverKey, id)),
    );
    final muted = ref.watch(
      settingsControllerProvider.select(
        (s) => s.isUserLocallyMuted(serverKey, id),
      ),
    );
    final controller = ref.read(settingsControllerProvider.notifier);
    final max = maxUserVolumeSlider;
    final shown = volume.clamp(0, max);
    final isDefault = volume == AccordSettings.defaultUserVolume && !muted;
    final isDesktop = shouldUseDesktopLayout(context);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: isDesktop ? 4 : 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: isDesktop,
            title: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          ListTile(
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    stream ? 'Stream Volume' : 'User Volume',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(muted ? 'Muted' : '$shown%'),
              ],
            ),
            subtitle: Slider(
              key: Key(stream ? 'stream-volume-slider' : 'user-volume-slider'),
              value: shown.toDouble(),
              max: max.toDouble(),
              divisions: max,
              label: '$shown%',
              onChanged: muted
                  ? null
                  : (v) => controller.setUserVolume(serverKey, id, v.round()),
            ),
          ),
          CheckboxListTile(
            key: Key(stream ? 'stream-mute-checkbox' : 'user-mute-checkbox'),
            dense: isDesktop,
            title: Text(
              stream ? 'Mute stream' : 'Mute for me',
              overflow: TextOverflow.ellipsis,
            ),
            value: muted,
            onChanged: (v) =>
                controller.setUserLocallyMuted(serverKey, id, v ?? false),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                key: Key(stream ? 'stream-volume-reset' : 'user-volume-reset'),
                onPressed: isDefault
                    ? null
                    : () => controller.resetUserVolume(serverKey, id),
                child: const Text('Reset'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
