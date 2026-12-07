import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/user/views/accord_profile_edit.dart';
import 'package:bonfire/shared/components/color_swatch_chip.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Auth extends AccordAuth {
  _Auth(this.fixtureClient, this.account);

  final AccordClient fixtureClient;
  final AccordSession account;

  @override
  AccordAuthState build() =>
      AccordAuthLoggedIn(client: fixtureClient, session: account);

  @override
  AccordClient? clientForKey(String key) =>
      key == account.key ? fixtureClient : null;
}

class _Connections extends ConnectionsController {
  _Connections(this.account);

  final AccordSession account;

  @override
  ConnectionsState build() => ConnectionsState(
    activeKey: account.key,
    connections: [
      AccordConnection(session: account, status: ConnectionStatus.ready),
    ],
  );
}

void main() {
  testWidgets(
    'Save stays anchored and tappable on a short narrow viewport (360x400)',
    (tester) async {
      tester.view.physicalSize = const Size(360, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final requests = <http.Request>[];
      final server = AccordServer.fromBaseUrl('https://accord.example.test');
      final account = AccordSession(
        server: server,
        token: 't',
        userId: 'u1',
        username: 'alice',
      );
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'data': {
                'id': 'u1',
                'username': 'alice',
                'display_name': 'Alice',
                'bio': 'Hello world',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWith(() => _Auth(client, account)),
            connectionsControllerProvider.overrideWith(
              () => _Connections(account),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAccordProfileEdit(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final saveButton = find.widgetWithText(FilledButton, 'Save');
      final cancelButton = find.widgetWithText(TextButton, 'Cancel');
      expect(saveButton, findsOneWidget);
      expect(cancelButton, findsOneWidget);

      // Save and Cancel remain anchored inside the 400px viewport.
      final saveRect = tester.getRect(saveButton);
      expect(saveRect.top, greaterThanOrEqualTo(0));
      expect(saveRect.bottom, lessThanOrEqualTo(400));

      // The form content scrolls independently to reach the avatar color swatches.
      final firstRgb = avatarColorPalette.first.$1;
      final swatch = find
          .byWidgetPredicate(
            (w) => w is ColorSwatchChip && w.color == Color(firstRgb),
          )
          .first;
      await tester.ensureVisible(swatch);
      await tester.pumpAndSettle();
      await tester.tap(swatch);
      await tester.pump();

      // Tap Save directly without scrolling it into view — it stayed anchored.
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      final patch = requests.lastWhere(
        (r) => r.method == 'PATCH' && r.url.path.endsWith('/users/@me'),
      );
      expect(jsonDecode(patch.body)['accent_color'], firstRgb & 0xFFFFFF);
      expect(find.text('Edit profile'), findsNothing);
    },
  );
}
