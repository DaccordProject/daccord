import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/messaging/utils/interaction_logic.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'app_commands.g.dart';

/// The slash commands members of a space can use: those of the bots that are
/// members there. Self-loads the first time it's watched and reloads on an
/// `application_commands.update` gateway event. `null` means "not loaded
/// yet".
@Riverpod(keepAlive: true)
class SpaceCommandsController extends _$SpaceCommandsController {
  @override
  List<AccordCommand>? build(String serverKey, String spaceId) {
    final client = ref.watchAccordClientFor(serverKey);
    if (client != null) unawaited(_load(client));
    return null;
  }

  Future<void> _load(AccordClient client) async {
    final result = await client.interactions.commandsForSpace(spaceId);
    if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) return;
    // Older servers without slash-command routes answer 404/405/501; treat
    // that cleanly as no commands rather than logging an error.
    if (!result.ok &&
        (result.statusCode == 404 ||
            result.statusCode == 405 ||
            result.statusCode == 501)) {
      state = const [];
      return;
    }
    final commands = result.listOrLog<AccordCommand>('commands for $spaceId');
    state = commands ?? const [];
  }

  /// Fetches the list again (a bot's commands changed).
  Future<void> reload(AccordClient client) => _load(client);
}

/// An interaction this client started and the application hasn't answered.
@immutable
class PendingInteraction {
  const PendingInteraction({
    required this.id,
    required this.channelId,
    this.serverKey = '',
    this.commandName,
    this.messageId,
    this.customId,
    this.failed = false,
  });

  final String id;
  final String channelId;
  final String serverKey;

  /// For a slash command: its name (shown in the message box).
  final String? commandName;

  /// For a component: the message and component it came from.
  final String? messageId;
  final String? customId;

  /// The application didn't answer in time.
  final bool failed;

  PendingInteraction asFailed() => PendingInteraction(
    id: id,
    channelId: channelId,
    serverKey: serverKey,
    commandName: commandName,
    messageId: messageId,
    customId: customId,
    failed: true,
  );
}

/// Interactions waiting for their application, keyed by server-scoped
/// interaction id. One that gets no `interaction.success` within
/// [interactionTimeout] turns [PendingInteraction.failed] for a few seconds,
/// then disappears.
@Riverpod(keepAlive: true)
class InteractionTracker extends _$InteractionTracker {
  final _timers = <String, Timer>{};

  /// Successes that arrived before the request that started them returned.
  final _early = <String>{};

  @override
  Map<String, PendingInteraction> build() {
    ref.onDispose(() {
      for (final timer in _timers.values) {
        timer.cancel();
      }
      _timers.clear();
    });
    return const {};
  }

  String _key(String id, String serverKey) =>
      serverKey.isEmpty ? id : '$serverKey::$id';

  void started(PendingInteraction pending) {
    final key = _key(pending.id, pending.serverKey);
    if (_early.remove(key)) return;
    state = {...state, key: pending};
    _timers[key]?.cancel();
    _timers[key] = Timer(interactionTimeout, () => _fail(key));
  }

  void succeeded(String id, {String serverKey = ''}) {
    final key = _key(id, serverKey);
    _timers.remove(key)?.cancel();
    if (!state.containsKey(key)) {
      _early.add(key);
      if (_early.length > 50) _early.remove(_early.first);
      return;
    }
    state = {...state}..remove(key);
  }

  void _fail(String key) {
    if (!ref.mounted) return;
    final pending = state[key];
    if (pending == null) return;
    state = {...state, key: pending.asFailed()};
    _timers[key] = Timer(
      const Duration(seconds: 5),
      () => _dismissKey(key),
    );
  }

  void dismiss(String id, {String serverKey = ''}) {
    _dismissKey(_key(id, serverKey));
  }

  void _dismissKey(String key) {
    if (!ref.mounted) return;
    _timers.remove(key)?.cancel();
    if (!state.containsKey(key)) return;
    state = {...state}..remove(key);
  }
}
