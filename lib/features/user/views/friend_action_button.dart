import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Stateful friend relationship action(s) for [user] on profile cards.
///
/// Fetches the current relationship on mount and refreshes after each change.
/// Hidden for self, bots, system accounts, blocked users, and while loading.
class FriendActionButton extends ConsumerStatefulWidget {
  const FriendActionButton({
    super.key,
    required this.user,
    this.enabled = true,
    this.onError,
  });

  final AccordUser user;
  final bool enabled;
  final ValueChanged<String?>? onError;

  @override
  ConsumerState<FriendActionButton> createState() => _FriendActionButtonState();
}

class _FriendActionButtonState extends ConsumerState<FriendActionButton> {
  int? _type;
  bool _loaded = false;
  bool _busy = false;
  int _loadGeneration = 0;

  bool _isEligible(String? selfId, String? homeDomain) {
    if (widget.user.id.isEmpty || widget.user.bot || widget.user.system) {
      return false;
    }
    if (selfId != null &&
        isSameUser(widget.user.id, selfId, localDomain: homeDomain)) {
      return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    if (_isEligible(ref.readUserId(), ref.readHomeDomain())) {
      _load();
    }
  }

  @override
  void didUpdateWidget(FriendActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.id != widget.user.id ||
        oldWidget.user.bot != widget.user.bot ||
        oldWidget.user.system != widget.user.system) {
      _loadGeneration++;
      _type = null;
      _loaded = false;
      if (_isEligible(ref.readUserId(), ref.readHomeDomain())) {
        _load();
      }
    }
  }

  Future<void> _load() async {
    final client = ref.accordClient;
    if (client == null) return;
    final generation = ++_loadGeneration;
    final result = await client.users.listRelationships();
    if (!mounted ||
        generation != _loadGeneration ||
        !identical(ref.accordClient, client)) {
      return;
    }
    if (!result.ok) return;
    final data = result.data;
    final relationships = data is List
        ? data.whereType<AccordRelationship>().toList()
        : const <AccordRelationship>[];
    ref.blockedUsers.sync(relationships);
    int? type;
    for (final item in relationships) {
      final targetId = item.user?.id;
      if (targetId == widget.user.id ||
          (targetId == null && item.id == widget.user.id)) {
        type = item.type;
        break;
      }
    }
    setState(() {
      _type = type;
      _loaded = true;
    });
  }

  Future<void> _runMutation(
    Future<RestResult> Function(AccordClient client) op, {
    required String successMessage,
    required String failureFallback,
  }) async {
    final client = ref.accordClient;
    if (client == null || _busy || !widget.enabled) return;
    widget.onError?.call(null);
    setState(() => _busy = true);
    try {
      final result = await op(client);
      if (!mounted || !identical(ref.accordClient, client)) return;
      if (result.ok) {
        showInfoSnack(context, successMessage);
        await _load();
      } else {
        final message = result.errorMessageOr(failureFallback);
        if (widget.onError != null) {
          widget.onError!(message);
        } else {
          showInfoSnack(context, message);
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addOrAccept() {
    final accepting = _type == accordPendingInRelationship;
    return _runMutation(
      (c) => c.users.putRelationship(widget.user.id, {
        'type': accordFriendRelationship,
      }),
      successMessage: accepting
          ? 'Friend request accepted'
          : 'Friend request sent',
      failureFallback: accepting
          ? 'Failed to accept friend request'
          : 'Failed to send friend request',
    );
  }

  Future<void> _declineOrCancel() {
    final declining = _type == accordPendingInRelationship;
    return _runMutation(
      (c) => c.users.deleteRelationship(widget.user.id),
      successMessage: declining
          ? 'Friend request declined'
          : 'Friend request cancelled',
      failureFallback: declining
          ? 'Failed to decline friend request'
          : 'Failed to cancel friend request',
    );
  }

  Future<void> _removeFriend() async {
    if (_busy || !widget.enabled) return;
    final name = accordUserName(widget.user, fallback: widget.user.id);
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove friend',
      message: 'Remove $name from your friends?',
      confirmLabel: 'Remove',
      danger: true,
    );
    if (confirmed != true || !mounted) return;
    await _runMutation(
      (c) => c.users.deleteRelationship(widget.user.id),
      successMessage: 'Friend removed',
      failureFallback: 'Failed to remove friend',
    );
  }

  @override
  Widget build(BuildContext context) {
    final selfId = ref.watchUserId();
    final homeDomain = ref.watchHomeDomain();
    if (!_isEligible(selfId, homeDomain) ||
        !_loaded ||
        _type == accordBlockedRelationship) {
      return const SizedBox.shrink();
    }

    final colors = BonfireThemeExtension.of(context);
    final disabled = _busy || !widget.enabled;

    if (_type == accordPendingInRelationship) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            key: const Key('profile-friend-action'),
            onPressed: disabled ? null : _addOrAccept,
            style: TextButton.styleFrom(foregroundColor: colors.green),
            icon: const Icon(Icons.person_add_alt_1, size: 18),
            label: const Text('Accept'),
          ),
          TextButton.icon(
            key: const Key('profile-friend-decline'),
            onPressed: disabled ? null : _declineOrCancel,
            style: TextButton.styleFrom(foregroundColor: colors.red),
            icon: const Icon(Icons.close, size: 18),
            label: const Text('Decline'),
          ),
        ],
      );
    }

    final (label, icon, color, onPressed) = switch (_type) {
      accordFriendRelationship => (
        'Remove friend',
        Icons.person_remove_outlined,
        colors.red,
        _removeFriend,
      ),
      accordPendingOutRelationship => (
        'Cancel request',
        Icons.person_remove_outlined,
        colors.dirtyWhite,
        _declineOrCancel,
      ),
      _ => (
        'Add friend',
        Icons.person_add_outlined,
        colors.green,
        _addOrAccept,
      ),
    };

    return TextButton.icon(
      key: const Key('profile-friend-action'),
      onPressed: disabled ? null : onPressed,
      style: TextButton.styleFrom(foregroundColor: color),
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}
