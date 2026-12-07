import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/router/controller.dart' show rootNavigatorKey;
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

/// Test hook invoked when [notifySpaceRemoval] fires, so unit tests without a
/// mounted `Navigator` can assert the notice text.
@visibleForTesting
void Function(String message)? debugOnSpaceRemovalNotice;

/// Displays a brief notice explaining that the user was removed from
/// [spaceName]. No-op when no root navigator context is mounted.
void notifySpaceRemoval(String spaceName) {
  final label = spaceName.trim().isEmpty ? 'the space' : spaceName;
  final message = 'You were removed from $label';
  final hook = debugOnSpaceRemovalNotice;
  if (hook != null) {
    hook(message);
    return;
  }
  final BuildContext? ctx;
  try {
    ctx = rootNavigatorKey.currentContext;
  } catch (_) {
    // Pure Dart unit tests without an initialized WidgetsBinding have no UI.
    return;
  }
  if (ctx != null && ctx.mounted) {
    showInfoSnack(ctx, message);
  }
}

/// Confirms, then leaves [space] on the [serverKey] connection — also deleting
/// the user's messages and data there when [deleteData] — and drops it from
/// the rail and active space lists. [onBusy] brackets the leave request.
/// Owner-guarded by callers: an owner must transfer ownership first.
Future<void> leaveSpace(
  BuildContext context,
  WidgetRef ref,
  AccordSpace space,
  String serverKey, {
  bool deleteData = false,
  ValueChanged<bool>? onBusy,
}) async {
  final confirmed = await showConfirmDialog(
    context,
    title: deleteData ? 'Leave & delete data' : "Leave '${space.name}'?",
    message: deleteData
        ? "This will permanently leave '${space.name}' and delete all your "
              'messages, reactions, and data from this server. Your account '
              'stays active. This cannot be undone.'
        : 'You will lose access to this server until you rejoin with an '
              'invite. Your messages stay on the server.',
    confirmLabel: deleteData ? 'Leave & delete' : 'Leave',
    danger: true,
  );
  if (confirmed != true || !context.mounted) return;

  final client = ref.read(accordAuthProvider.notifier).clientForKey(serverKey);
  if (client == null) return;
  // The route can close while leaving; cache updates belong to its app scope.
  final container = ProviderScope.containerOf(context, listen: false);
  onBusy?.call(true);
  final result = await client.members.leaveMe(space.id, deleteData: deleteData);
  if (context.mounted) onBusy?.call(false);
  if (!result.ok) {
    if (context.mounted) {
      showErrorSnack(context, result, prefix: 'Failed to leave');
    }
    return;
  }
  forgetSpace(container.read, serverKey, space.id, exists: container.exists);
  if (!context.mounted) return;
  showInfoSnack(
    context,
    deleteData
        ? "Left '${space.name}' and deleted your data"
        : "Left '${space.name}'",
  );
}

/// Drops [spaceId] from the [serverKey] connection's rail cache, the active
/// space list (when that connection is active), the open-tab strip, and any
/// active voice session in that space. The home screen then falls back to
/// another space, which is what moves a user off a space they were viewing.
/// Shared by leaving a space and by losing it (deleted, kicked or banned).
///
/// [read] is a `Ref.read` or `ProviderContainer.read`. Pass [exists]
/// (`ref.exists` / `container.exists`) so an idle [voiceControllerProvider]
/// isn't lazily initialized just to check whether a call is active.
void forgetSpace(
  T Function<T>(ProviderListenable<T> provider) read,
  String serverKey,
  String spaceId, {
  bool Function(ProviderBase<Object?> provider)? exists,
}) {
  if (exists == null || exists(voiceControllerProvider)) {
    final voice = read(voiceControllerProvider);
    if (voice.isConnected &&
        voice.serverKey == serverKey &&
        voice.spaceId == spaceId) {
      read(
        voiceControllerProvider.notifier,
      ).handleForcedDisconnect(voice.channelId);
    }
  }
  read(voiceStatesControllerProvider(serverKey).notifier).removeSpace(spaceId);
  read(connectionsControllerProvider.notifier).removeSpace(serverKey, spaceId);
  if (read(connectionsControllerProvider).activeKey == serverKey) {
    read(spacesControllerProvider.notifier).removeSpace(spaceId);
  }
  read(openTabsControllerProvider.notifier).removeForSpace(serverKey, spaceId);
}
