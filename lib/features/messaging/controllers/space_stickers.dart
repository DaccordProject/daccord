import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/list_ext.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'space_stickers.g.dart';

/// A space's custom stickers, keyed by server connection and space ID.
///
/// Self-loads the first time it is watched and is kept in sync by `sticker.*`
/// gateway events. `null` means "not loaded yet"; an empty list means the space
/// has no custom stickers (or the server does not support stickers).
@Riverpod(keepAlive: true)
class SpaceStickersController extends _$SpaceStickersController {
  @override
  List<AccordSticker>? build(String serverKey, String spaceId) {
    final client = ref.watchAccordClientFor(serverKey);
    if (client != null) unawaited(_load(client));
    return null;
  }

  Future<void> _load(AccordClient client) async {
    final stickers = (await client.stickers.list(
      spaceId,
    )).listOrLog<AccordSticker>('stickers for $spaceId');
    if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) return;
    state = stickers ?? const [];
  }

  /// Inserts [sticker] or replaces an existing entry with the same ID.
  void upsert(AccordSticker sticker) {
    state = (state ?? const <AccordSticker>[]).upsertById(sticker, (s) => s.id);
  }

  /// Removes [stickerId] from the cache when present.
  void remove(String stickerId) {
    final current = state;
    if (current == null) return;
    state = current.removeById(stickerId, (s) => s.id);
  }
}
