import '../../models/welcome_screen.dart';
import '../endpoint_base.dart';
import '../rest_result.dart';

/// Space welcome-screen configuration routes.
class WelcomeScreenApi extends EndpointBase {
  WelcomeScreenApi(super.rest);

  /// Fetches a space's welcome screen. On success [RestResult.data] is an
  /// [AccordWelcomeScreen].
  Future<RestResult> get(String spaceId) async {
    final result = await rest.makeRequest(
      'GET',
      '/spaces/${Uri.encodeComponent(spaceId)}/welcome-screen',
    );
    return result.deserialize(AccordWelcomeScreen.fromJson);
  }

  /// Replaces a space's welcome screen (requires `manage_space`). On success
  /// [RestResult.data] is the updated [AccordWelcomeScreen].
  Future<RestResult> update(String spaceId, AccordWelcomeScreen screen) async {
    final result = await rest.makeRequest(
      'PATCH',
      '/spaces/${Uri.encodeComponent(spaceId)}/welcome-screen',
      body: screen.toJson(),
    );
    return result.deserialize(AccordWelcomeScreen.fromJson);
  }
}
