import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/controllers/server_limits.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/new_space_permissions.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Longest space name the server accepts.
const maxSpaceNameLength = 100;

/// Whether the active account may create spaces on its current server.
///
/// Guest sessions are read-only. When the server restricts space creation
/// ([allowUserSpaceCreation] is `false`), only server administrators
/// (`session.isAdmin`) may create spaces.
bool canCreateSpaces(
  AccordAuthState state, {
  bool allowUserSpaceCreation = true,
}) =>
    state is AccordAuthLoggedIn &&
    !state.session.isGuest &&
    (allowUserSpaceCreation || state.session.isAdmin);

/// Creates a space named [name] on the active connection and shows it in the
/// rail straight away. Returns the new space, or a human-readable error.
Future<({AccordSpace? space, String? error})> createOwnedSpace(
  WidgetRef ref,
  String name,
) async {
  final auth = ref.read(accordAuthProvider);
  final limits = ref.read(serverLimitsControllerProvider);
  if (!canCreateSpaces(
    auth,
    allowUserSpaceCreation: limits.allowUserSpaceCreation,
  )) {
    final message = auth is AccordAuthLoggedIn && !auth.session.isGuest
        ? 'Only server administrators can create spaces on this server'
        : 'Sign in to a server to create a space';
    return (space: null, error: message);
  }
  final session = (auth as AccordAuthLoggedIn).session;
  final client = auth.client;
  final trimmed = name.trim();
  if (trimmed.isEmpty) return (space: null, error: 'Enter a space name');
  if (trimmed.length > maxSpaceNameLength) {
    return (
      space: null,
      error: 'Space names can be at most $maxSpaceNameLength characters',
    );
  }

  final result = await client.spaces.create({'name': trimmed});
  if (!result.ok) {
    return (
      space: null,
      error: result.errorMessageOr('Failed to create space'),
    );
  }
  final space = result.data;
  if (space is! AccordSpace || space.id.isEmpty) {
    return (space: null, error: 'Server returned no space');
  }
  final normalized = await normalizeNewSpaceEveryoneRole(client, space);
  if (normalized != null && !normalized.ok) {
    return (
      space: null,
      error: normalized.errorMessageOr(
        'Space created, but its default mention permission could not be secured',
      ),
    );
  }

  ref
      .read(connectionsControllerProvider.notifier)
      .upsertSpace(session.key, space);
  if (ref.read(connectionsControllerProvider).activeKey == session.key) {
    ref.read(spacesControllerProvider.notifier).upsertSpace(space);
  }
  return (space: space, error: null);
}
