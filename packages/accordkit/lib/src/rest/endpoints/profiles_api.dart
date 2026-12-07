import '../../models/profile_extras.dart';
import '../endpoint_base.dart';
import '../rest_result.dart';

/// Profile extras (pronouns, theme colours) and private notes.
class ProfilesApi extends EndpointBase {
  ProfilesApi(super.rest);

  /// Fetches [userId]'s profile extras, including the signed-in user's private
  /// note about them when [userId] is not `@me`.
  Future<RestResult> get(String userId) async {
    final result = await rest.makeRequest('GET', '/users/$userId/profile');
    return result.deserialize(AccordProfileExtras.fromJson);
  }

  /// Fetches the signed-in user's own profile extras.
  Future<RestResult> getMine() => get('@me');

  /// Updates the signed-in user's profile extras; a key set to `null` clears
  /// that field, while an omitted key leaves it unchanged.
  Future<RestResult> updateMine(Map<String, dynamic> data) async {
    final result =
        await rest.makeRequest('PATCH', '/users/@me/profile', body: data);
    return result.deserialize(AccordProfileExtras.fromJson);
  }

  /// Lists all private notes kept by the signed-in user (`{userId: note}`).
  Future<RestResult> listNotes() {
    return rest.makeRequest('GET', '/users/@me/notes');
  }

  /// Saves the signed-in user's private note about [userId]; an empty note
  /// removes it.
  Future<RestResult> setNote(String userId, String note) {
    return rest
        .makeRequest('PUT', '/users/@me/notes/$userId', body: {'note': note});
  }
}
