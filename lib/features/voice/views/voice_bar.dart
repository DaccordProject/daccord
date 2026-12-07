import 'package:bonfire/shared/utils/client_access.dart';
import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_soundboard.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/features/voice/views/mic_level_meter.dart';
import 'package:bonfire/features/voice/views/push_to_talk_button.dart';
import 'package:bonfire/features/voice/views/screen_share_picker.dart';
import 'package:bonfire/features/voice/views/voice_connection_info.dart';
import 'package:bonfire/features/voice/views/voice_settings_screen.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The voice-connection card shown above the user panel while connected to a
/// channel: a bold status line + `channel / space` subtitle over a compact row
/// of camera / screen-share / soundboard / voice-settings / disconnect buttons
/// (mute and deafen live in the user panel directly beneath, unless
/// [showAudioControls] is enabled).
class VoiceBar extends ConsumerStatefulWidget {
  const VoiceBar({super.key, this.onTapStatus, this.showAudioControls = false});

  /// Called when the status row is tapped — the host opens the voice view for
  /// the connected channel.
  final VoidCallback? onTapStatus;

  /// When true (e.g. embed mode without a bottom [UserPanel]), keeps mute and
  /// deafen toggles directly inside this bar.
  final bool showAudioControls;

  @override
  ConsumerState<VoiceBar> createState() => _VoiceBarState();
}

class _VoiceBarState extends ConsumerState<VoiceBar> {
  Timer? _errorTimer;

  @override
  void dispose() {
    _errorTimer?.cancel();
    super.dispose();
  }

  void _scheduleErrorClear() {
    _errorTimer?.cancel();
    _errorTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) ref.read(voiceControllerProvider.notifier).clearError();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final voice = ref.watch(voiceControllerProvider);
    if (!voice.isConnected) return const SizedBox.shrink();

    // Capture/connection failures remain actionable until a retry succeeds.
    // Dismissing them would make a broken call look healthy again.
    final persistentError =
        voice.sessionState == VoiceSessionState.failed ||
        (voice.selfMute && (voice.error?.startsWith('Microphone ') ?? false));
    if (persistentError || voice.error == null) {
      _errorTimer?.cancel();
    } else {
      _scheduleErrorClear();
    }

    final channelName = voice.spaceId == null
        ? null
        : ref
              .watch(
                accordChannelsControllerProvider(
                  ref.readActiveServerKey() ?? '',
                  voice.spaceId!,
                ),
              )
              ?.firstWhereOrNull((c) => c.id == voice.channelId)
              ?.name;

    final spaceId = voice.spaceId;
    var canUseSoundboard = false;
    var canManageSoundboard = false;
    if (spaceId != null) {
      final space = ref.watch(
        spacesControllerProvider.select(
          (s) => s?.firstWhereOrNull((sp) => sp.id == spaceId),
        ),
      );
      final perms = ref.watchAccordPermissions(space, spaceId);
      canUseSoundboard = accordHasPermission(
        perms,
        AccordPermission.useSoundboard,
      );
      canManageSoundboard = accordHasPermission(
        perms,
        AccordPermission.manageSoundboard,
      );
    }

    final spaceName = spaceId == null
        ? null
        : ref.watch(
            spacesControllerProvider.select(
              (s) => s?.firstWhereOrNull((sp) => sp.id == spaceId)?.name,
            ),
          );
    final (statusText, statusColor) = _status(voice, colors);
    final where = [
      if (channelName != null) channelName,
      if (spaceName != null) spaceName,
    ].join(' / ');
    // Only read while the mic is live, like the level meter below.
    final pttSettings = voice.selfMute
        ? null
        : ref.watch(
            settingsControllerProvider.select(
              (s) => (enabled: s.pushToTalk, keyLabel: s.pushToTalkKeyLabel),
            ),
          );
    final pushToTalk = pttSettings?.enabled ?? false;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.lerp(colors.foreground, colors.darkGray, 0.5),
        border: Border(
          top: BorderSide(color: colors.background, width: 1),
          bottom: BorderSide(color: colors.background, width: 1),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: widget.onTapStatus,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Tooltip(
                                message: where.isEmpty
                                    ? statusText
                                    : '$statusText — $where',
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      statusText,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium!
                                          .copyWith(
                                            color: statusColor,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (where.isNotEmpty)
                                      Text(
                                        where,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall!
                                            .copyWith(color: colors.gray),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('voice-bar-connection-info'),
                    tooltip: 'Connection info',
                    onPressed: () => showVoiceConnectionInfo(context),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    icon: Icon(
                      Icons.network_check,
                      size: 16,
                      color: colors.gray,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (voice.sessionState == VoiceSessionState.failed)
                TextButton.icon(
                  onPressed: () => ref
                      .read(voiceControllerProvider.notifier)
                      .join(voice.channelId!, voice.spaceId),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry connection'),
                ),
              Row(
                children: [
                  if (widget.showAudioControls) ...[
                    _VoiceButton(
                      key: const Key('voice-bar-mute'),
                      icon: voice.selfMute || !voice.canSpeak
                          ? Icons.mic_off
                          : Icons.mic,
                      tooltip:
                          voice.speakBlockedReason ??
                          (voice.selfMute ? 'Unmute' : 'Mute'),
                      active: voice.selfMute || !voice.canSpeak,
                      activeColor: colors.red,
                      onPressed: () => ref
                          .read(voiceControllerProvider.notifier)
                          .toggleMute(),
                    ),
                    _VoiceButton(
                      key: const Key('voice-bar-deafen'),
                      icon: voice.selfDeaf || voice.serverDeaf
                          ? Icons.headset_off
                          : Icons.headset,
                      tooltip: voice.serverDeaf
                          ? 'A moderator has deafened you.'
                          : (voice.selfDeaf ? 'Undeafen' : 'Deafen'),
                      active: voice.selfDeaf || voice.serverDeaf,
                      activeColor: colors.red,
                      onPressed: () => ref
                          .read(voiceControllerProvider.notifier)
                          .toggleDeafen(),
                    ),
                  ],
                  if (!voice.inStageAudience)
                    _VoiceButton(
                      key: const Key('voice-bar-camera'),
                      icon: voice.selfVideo
                          ? Icons.videocam_off
                          : Icons.videocam,
                      tooltip: voice.selfVideo ? 'Stop camera' : 'Camera',
                      active: voice.selfVideo,
                      activeColor: colors.green,
                      onPressed: () => ref
                          .read(voiceControllerProvider.notifier)
                          .toggleVideo(),
                    ),
                  if (canShareScreen && !voice.inStageAudience)
                    _VoiceButton(
                      icon: voice.selfStream
                          ? Icons.stop_screen_share
                          : Icons.screen_share,
                      tooltip: voice.selfStream
                          ? 'Stop sharing'
                          : 'Screen share',
                      active: voice.selfStream,
                      activeColor: colors.green,
                      onPressed: () =>
                          toggleScreenShareWithPicker(context, ref),
                    ),
                  if (canUseSoundboard &&
                      spaceId != null &&
                      !voice.inStageAudience)
                    _VoiceButton(
                      icon: Icons.graphic_eq,
                      tooltip: 'Soundboard',
                      active: false,
                      activeColor: colors.primary,
                      onPressed: () => showAccordSoundboard(
                        context,
                        spaceId: spaceId,
                        canManage: canManageSoundboard,
                      ),
                    ),
                  const Spacer(),
                  _VoiceButton(
                    icon: Icons.settings,
                    tooltip: 'Voice settings',
                    active: false,
                    activeColor: colors.primary,
                    onPressed: () => showVoiceSettings(context),
                  ),
                  _VoiceButton(
                    key: const Key('voice-bar-disconnect'),
                    icon: Icons.call_end,
                    tooltip: 'Disconnect',
                    active: false,
                    activeColor: colors.red,
                    iconColor: colors.red,
                    onPressed: () =>
                        ref.read(voiceControllerProvider.notifier).leave(),
                  ),
                ],
              ),
              if (pushToTalk) ...[
                const SizedBox(height: 6),
                PushToTalkButton(
                  key: const Key('push-to-talk-button'),
                  compact: true,
                  active: voice.pushToTalkActive,
                  keyLabel: pttSettings!.keyLabel,
                  onChanged: (pressed) => ref
                      .read(voiceControllerProvider.notifier)
                      .setPushToTalkPressed(pressed),
                ),
              ],
              // Live mic-activity meter — shows the user their input is picked up.
              if (!voice.selfMute && voice.canSpeak) ...[
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: MicLevelMeter(
                    height: 4,
                    threshold: ref.watch(
                      settingsControllerProvider.select(
                        (s) => s.speakingThreshold,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  (String, Color) _status(VoiceConnection voice, BonfireThemeExtension colors) {
    if (voice.error != null) return (voice.error!, colors.red);
    // Tell the user *why* they've dimmed out in the participant list — an AFK
    // badge nobody explains is just a mystery.
    if (voice.isAfk && voice.sessionState == VoiceSessionState.connected) {
      return ('Away', colors.yellow);
    }
    switch (voice.sessionState) {
      case VoiceSessionState.connected:
        return ('Voice Connected', colors.green);
      case VoiceSessionState.connecting:
        return ('Connecting…', colors.yellow);
      case VoiceSessionState.reconnecting:
        return ('Reconnecting…', colors.yellow);
      case VoiceSessionState.failed:
        return ('Connection failed', colors.red);
      case VoiceSessionState.disconnected:
        return ('Voice', colors.gray);
    }
  }
}

class _VoiceButton extends StatelessWidget {
  const _VoiceButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.activeColor,
    required this.onPressed,
    this.iconColor,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final Color activeColor;
  final Color? iconColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Material(
        color: active ? activeColor.withValues(alpha: 0.3) : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: 18, color: iconColor ?? colors.dirtyWhite),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
      ),
    );
  }
}
