import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/events/controllers/presence.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/member/views/accord_member_avatar.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/user/views/self_status_button.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The user bar anchored at the foot of the channel column: avatar with status
/// dot, display name and custom status (clicking opens status, account switch,
/// and log out), plus mic mute, headset deafen, and settings buttons.
class UserPanel extends ConsumerWidget {
  const UserPanel({
    super.key,
    required this.onOpenSettings,
    required this.onLogout,
    this.onSwitchAccount,
  });

  final VoidCallback onOpenSettings;
  final VoidCallback? onSwitchAccount;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final userId = ref.watchUserId();
    final serverKey = ref.watchActiveServerKey() ?? '';
    final user = userId == null
        ? null
        : ref.watch(
            accordUsersControllerProvider(
              serverKey,
            ).select((users) => users[userId]),
          );
    final status = ref.watch(
      activePresencesProvider.select(
        (p) => userId == null ? 'offline' : accordPresenceStatus(p, userId),
      ),
    );
    final customStatus = ref.watch(
      activePresencesProvider.select(
        (p) => userId == null ? null : accordCustomStatus(p, userId),
      ),
    );
    // The users cache may not hold us yet: backfill ourselves, and meanwhile
    // display the signed-in username rather than a raw snowflake ID.
    if (user == null && userId != null && serverKey.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ref
            .read(accordUsersControllerProvider(serverKey).notifier)
            .ensure(userId);
      });
    }
    final sessionName = ref.watch(
      accordAuthProvider.select(
        (s) => s is AccordAuthLoggedIn ? s.session.username : null,
      ),
    );
    final name = accordUserName(user, fallback: sessionName ?? userId ?? '');
    final rawUsername = user?.username ?? sessionName ?? '';
    final subtitle = (customStatus?.isNotEmpty ?? false)
        ? customStatus!
        : (rawUsername.isNotEmpty && rawUsername != name ? rawUsername : '');
    final voice = ref.watch(voiceControllerProvider);
    final voiceNotifier = ref.read(voiceControllerProvider.notifier);
    final muted = voice.selfMute || voice.selfDeaf || !voice.canSpeak;
    final deafened = voice.selfDeaf || voice.serverDeaf;

    return Container(
      key: const Key('user-panel'),
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: Color.lerp(colors.foreground, colors.darkGray, 0.5),
      child: Row(
        children: [
          Expanded(
            child: SelfStatusButton(
              extras: [
                if (onSwitchAccount != null)
                  SelfStatusExtra(
                    label: 'Switch account',
                    icon: Icons.switch_account,
                    onSelected: onSwitchAccount!,
                  ),
                SelfStatusExtra(
                  label: 'Log out',
                  icon: Icons.logout,
                  onSelected: onLogout,
                  destructive: true,
                ),
              ],
              child: Row(
                children: [
                  AccordMemberAvatar(
                    avatarUrl: user == null
                        ? null
                        : accordAvatarUrl(user, ref.watchCdnUrl()),
                    initial: accordInitial(name),
                    radius: 15,
                    backgroundColor: accordIdColor(userId ?? ''),
                    status: status,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.dirtyWhite,
                          ),
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.gray,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          _PanelButton(
            key: const Key('user-panel-mute'),
            tooltip:
                voice.speakBlockedReason ??
                (voice.selfMute ? 'Unmute' : 'Mute'),
            icon: muted ? Icons.mic_off : Icons.mic,
            active: muted,
            onPressed: voiceNotifier.toggleMute,
          ),
          _PanelButton(
            key: const Key('user-panel-deafen'),
            tooltip: voice.serverDeaf
                ? 'A moderator has deafened you.'
                : (voice.selfDeaf ? 'Undeafen' : 'Deafen'),
            icon: deafened ? Icons.headset_off : Icons.headset,
            active: deafened,
            onPressed: voiceNotifier.toggleDeafen,
          ),
          _PanelButton(
            key: const Key('user-panel-settings'),
            tooltip: 'User settings',
            icon: Icons.settings,
            active: false,
            onPressed: onOpenSettings,
          ),
        ],
      ),
    );
  }
}

class _PanelButton extends StatelessWidget {
  const _PanelButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;

  /// Muted / deafened: drawn in red as a clear active-warning state.
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      icon: Icon(
        icon,
        size: 18,
        color: active ? colors.red : colors.dirtyWhite,
      ),
    );
  }
}
