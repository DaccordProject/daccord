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
import 'package:bonfire/features/voice/views/mic_level_meter.dart';
import 'package:bonfire/features/voice/views/screen_share_picker.dart';
import 'package:bonfire/features/voice/views/voice_settings_screen.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The voice-connection panel shown above the user controls while connected to
/// a channel. Ports the reference client's `voice_bar.gd`: a status row
/// (channel name + pulsing connection dot, with transient errors) over a row of
/// mute / deafen / video / screen-share / disconnect buttons.
class VoiceBar extends ConsumerStatefulWidget {
  const VoiceBar({super.key, this.onTapStatus});

  /// Called when the status row is tapped — the host opens the voice view for
  /// the connected channel.
  final VoidCallback? onTapStatus;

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

    final (statusText, statusColor) = _status(voice, colors, channelName);

    return Material(
      color: colors.darkGray,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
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
                        message: statusText,
                        child: Text(
                          statusText,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.labelMedium!.copyWith(color: statusColor),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
                _VoiceButton(
                  icon: voice.selfMute ? Icons.mic_off : Icons.mic,
                  tooltip: voice.selfMute ? 'Unmute' : 'Mute',
                  active: voice.selfMute,
                  activeColor: colors.red,
                  onPressed: () =>
                      ref.read(voiceControllerProvider.notifier).toggleMute(),
                ),
                _VoiceButton(
                  icon: voice.selfDeaf ? Icons.headset_off : Icons.headset,
                  tooltip: voice.selfDeaf ? 'Undeafen' : 'Deafen',
                  active: voice.selfDeaf,
                  activeColor: colors.red,
                  onPressed: () =>
                      ref.read(voiceControllerProvider.notifier).toggleDeafen(),
                ),
                _VoiceButton(
                  icon: voice.selfVideo ? Icons.videocam_off : Icons.videocam,
                  tooltip: voice.selfVideo ? 'Stop camera' : 'Camera',
                  active: voice.selfVideo,
                  activeColor: colors.green,
                  onPressed: () =>
                      ref.read(voiceControllerProvider.notifier).toggleVideo(),
                ),
                if (!kIsWeb)
                  _VoiceButton(
                    icon: voice.selfStream
                        ? Icons.stop_screen_share
                        : Icons.screen_share,
                    tooltip: voice.selfStream ? 'Stop sharing' : 'Screen share',
                    active: voice.selfStream,
                    activeColor: colors.green,
                    onPressed: () => toggleScreenShareWithPicker(context, ref),
                  ),
                if (canUseSoundboard && spaceId != null)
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
            // Hold-to-talk button & live mic-activity meter — only built while
            // not self-muted (avoids reading settings when muted).
            if (!voice.selfMute) ...[
              if (ref.watch(
                settingsControllerProvider.select((s) => s.pushToTalk),
              )) ...[
                const SizedBox(height: 6),
                _PushToTalkButton(
                  keyLabel: ref.watch(
                    settingsControllerProvider.select(
                      (s) => s.pushToTalkKeyLabel,
                    ),
                  ),
                  onPressedChanged: (pressed) => ref
                      .read(voiceControllerProvider.notifier)
                      .setPushToTalkPressed(pressed),
                ),
              ],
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
    );
  }

  (String, Color) _status(
    VoiceConnection voice,
    BonfireThemeExtension colors,
    String? channelName,
  ) {
    if (voice.error != null) return (voice.error!, colors.red);
    // Tell the user *why* they've dimmed out in the participant list — an AFK
    // badge nobody explains is just a mystery.
    if (voice.isAfk && voice.sessionState == VoiceSessionState.connected) {
      return ('Away — ${channelName ?? 'Voice'}', colors.yellow);
    }
    switch (voice.sessionState) {
      case VoiceSessionState.connected:
        return (channelName ?? 'Voice connected', colors.green);
      case VoiceSessionState.connecting:
        return ('Connecting…', colors.yellow);
      case VoiceSessionState.reconnecting:
        return ('Reconnecting…', colors.yellow);
      case VoiceSessionState.failed:
        return ('Connection failed', colors.red);
      case VoiceSessionState.disconnected:
        return (channelName ?? 'Voice', colors.gray);
    }
  }
}

class _PushToTalkButton extends StatefulWidget {
  const _PushToTalkButton({
    required this.keyLabel,
    required this.onPressedChanged,
  });

  final String keyLabel;
  final ValueChanged<bool> onPressedChanged;

  @override
  State<_PushToTalkButton> createState() => _PushToTalkButtonState();
}

class _PushToTalkButtonState extends State<_PushToTalkButton> {
  bool _held = false;

  void _setHeld(bool held) {
    if (_held == held) return;
    setState(() => _held = held);
    widget.onPressedChanged(held);
  }

  @override
  void dispose() {
    if (_held) widget.onPressedChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Listener(
      onPointerDown: (_) => _setHeld(true),
      onPointerUp: (_) => _setHeld(false),
      onPointerCancel: (_) => _setHeld(false),
      child: Container(
        key: const Key('push-to-talk-button'),
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
        decoration: BoxDecoration(
          color: _held
              ? colors.green.withValues(alpha: 0.25)
              : colors.foreground,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: _held ? colors.green : colors.gray.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _held ? Icons.mic : Icons.mic_none,
              size: 16,
              color: _held ? colors.green : colors.dirtyWhite,
            ),
            const SizedBox(width: 6),
            Text(
              _held ? 'Transmitting…' : 'Hold to talk (${widget.keyLabel})',
              style: Theme.of(context).textTheme.labelMedium!.copyWith(
                color: _held ? colors.green : colors.dirtyWhite,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VoiceButton extends StatelessWidget {
  const _VoiceButton({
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
