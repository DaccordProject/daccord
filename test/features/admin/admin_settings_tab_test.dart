import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/admin/views/admin_settings_tab.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/server/controllers/server_limits.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

class _SignedIn extends AccordAuth {
  _SignedIn(this._state);

  final AccordAuthState _state;

  @override
  AccordAuthState build() => _state;
}

final _server = AccordServer.fromBaseUrl('https://accord.example.test');

void main() {
  testWidgets(
    'toggles allow_user_space_creation, saves it and refreshes server limits',
    (tester) async {
      var allowCreation = true;
      Map<String, dynamic>? savedPatch;
      final client = AccordClient(
        token: 'admin-token',
        baseUrl: _server.baseUrl,
        gatewayUrl: _server.gatewayUrl,
        cdnUrl: _server.cdnUrl,
        httpClient: MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/admin/settings')) {
            return _json({
              'data': {
                'server_name': 'Daccord',
                'registration_policy': 'open',
                'allow_user_space_creation': allowCreation,
                'max_spaces': 0,
                'max_members_per_space': 0,
                'motd': '',
                'public_listing': false,
                'tos_enabled': false,
                'tos_version': 1,
              },
            });
          }
          if (request.method == 'PATCH' &&
              request.url.path.endsWith('/admin/settings')) {
            savedPatch = jsonDecode(request.body) as Map<String, dynamic>;
            allowCreation = savedPatch!['allow_user_space_creation'] as bool;
            return _json({
              'data': {'allow_user_space_creation': allowCreation},
            });
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/settings')) {
            return _json({
              'data': {'allow_user_space_creation': allowCreation},
            });
          }
          return _json({}, 404);
        }),
      );
      final session = AccordSession(
        server: _server,
        token: 'admin-token',
        userId: 'a1',
        username: 'admin',
        isAdmin: true,
      );
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(
            () => _SignedIn(
              AccordAuthLoggedIn(client: client, session: session),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(client.dispose);

      // Seed the limits provider so we can verify saving refreshes it.
      container.read(serverLimitsControllerProvider);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const Scaffold(body: AdminSettingsTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.widgetWithText(
        SwitchListTile,
        'Allow users to create spaces',
      );
      expect(toggle, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

      await tester.tap(find.widgetWithText(FilledButton, 'Save settings'));
      await tester.pumpAndSettle();

      expect(savedPatch?['allow_user_space_creation'], isFalse);
      expect(
        container.read(serverLimitsControllerProvider).allowUserSpaceCreation,
        isFalse,
      );
    },
  );

  testWidgets(
    'hides the space creation switch when talking to an older server',
    (tester) async {
      Map<String, dynamic>? savedPatch;
      final client = AccordClient(
        token: 'admin-token',
        baseUrl: _server.baseUrl,
        gatewayUrl: _server.gatewayUrl,
        cdnUrl: _server.cdnUrl,
        httpClient: MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/admin/settings')) {
            return _json({
              'data': {
                'server_name': 'Old Server',
                'registration_policy': 'open',
                'max_spaces': 0,
                'max_members_per_space': 0,
                'motd': '',
                'public_listing': false,
                'tos_enabled': false,
                'tos_version': 1,
              },
            });
          }
          if (request.method == 'PATCH' &&
              request.url.path.endsWith('/admin/settings')) {
            savedPatch = jsonDecode(request.body) as Map<String, dynamic>;
            return _json({'data': {}});
          }
          return _json({'data': {}});
        }),
      );
      final session = AccordSession(
        server: _server,
        token: 'admin-token',
        userId: 'a1',
        username: 'admin',
        isAdmin: true,
      );
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(
            () => _SignedIn(
              AccordAuthLoggedIn(client: client, session: session),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(client.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const Scaffold(body: AdminSettingsTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(SwitchListTile, 'Allow users to create spaces'),
        findsNothing,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Save settings'));
      await tester.pumpAndSettle();

      expect(savedPatch?.containsKey('allow_user_space_creation'), isFalse);
    },
  );
}
