import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/notifications/utils/notification_gate.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/views/accord_settings_screen.dart';
import 'package:bonfire/features/spaces/views/accord_invites.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSettingsController extends SettingsController {
  _FakeSettingsController([this._initial = const AccordSettings()]);
  final AccordSettings _initial;

  @override
  AccordSettings build() => _initial;

  @override
  void setStreamerMode(bool enabled) {
    state = state.copyWith(streamerMode: enabled);
  }
}

void main() {
  group('AccordSettings streamerMode', () {
    test('defaults to false and round-trips through JSON', () {
      expect(const AccordSettings().streamerMode, isFalse);
      expect(AccordSettings.fromJson(const {}).streamerMode, isFalse);

      final enabled = const AccordSettings().copyWith(streamerMode: true);
      expect(enabled.streamerMode, isTrue);
      expect(enabled.toJson()['streamerMode'], isTrue);
      expect(AccordSettings.fromJson(enabled.toJson()).streamerMode, isTrue);
    });
  });

  group('MessageNotificationGate streamer mode', () {
    test('silences mentions and DMs when streamer mode is on', () {
      expect(
        MessageNotificationGate.shouldNotify(
          notificationsEnabled: true,
          suppressEveryone: false,
          isOwnMessage: false,
          isVisibleChannel: false,
          mentionsMe: true,
          mentionEveryone: false,
          streamerMode: false,
        ),
        isTrue,
      );
      expect(
        MessageNotificationGate.shouldNotify(
          notificationsEnabled: true,
          suppressEveryone: false,
          isOwnMessage: false,
          isVisibleChannel: false,
          mentionsMe: true,
          mentionEveryone: false,
          streamerMode: true,
        ),
        isFalse,
      );
      expect(
        MessageNotificationGate.shouldNotify(
          notificationsEnabled: true,
          suppressEveryone: false,
          isOwnMessage: false,
          isVisibleChannel: false,
          mentionsMe: false,
          mentionEveryone: false,
          isDirectMessage: true,
          streamerMode: true,
        ),
        isFalse,
      );
    });
  });

  group('AccordSettingsScreen streamer mode toggle', () {
    testWidgets('toggles streamer mode on narrow (mobile) layout', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              () => _FakeSettingsController(),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                theme: buildAppTheme(AppThemePreset.dark),
                home: const AccordSettingsScreen(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('settings-streamer-mode'));
      await tester.scrollUntilVisible(toggle, 200);
      expect(toggle, findsOneWidget);
      expect(container.read(settingsControllerProvider).streamerMode, isFalse);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(settingsControllerProvider).streamerMode, isTrue);
    });

    testWidgets(
      'toggles streamer mode on wide (desktop) layout under Accessibility',
      (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              () => _FakeSettingsController(),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                theme: buildAppTheme(AppThemePreset.dark),
                home: const AccordSettingsScreen(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('settings-sidebar')),
          matching: find.text('Accessibility'),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('settings-streamer-mode'));
      await tester.ensureVisible(toggle);
      expect(toggle, findsOneWidget);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(container.read(settingsControllerProvider).streamerMode, isTrue);
    });
  });

  group('AccordInvites streamer mode redaction', () {
    Widget invitesHost({required bool streamerMode}) {
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'data': [
                {
                  'code': 'SECRET42',
                  'space_id': 's1',
                  'uses': 2,
                  'max_uses': 10,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(client.dispose);

      return ProviderScope(
        overrides: [
          accordAuthProvider.overrideWithValue(
            AccordAuthLoggedIn(
              client: client,
              session: AccordSession(
                server: server,
                token: 't',
                userId: 'u1',
                username: 'me',
              ),
            ),
          ),
          settingsControllerProvider.overrideWith(
            () => _FakeSettingsController(
              AccordSettings(streamerMode: streamerMode),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showAccordInvites(context, spaceId: 's1'),
                child: const Text('Invites'),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('hides invite codes when streamer mode is enabled', (
      tester,
    ) async {
      await tester.pumpWidget(invitesHost(streamerMode: true));
      await tester.tap(find.text('Invites'));
      await tester.pumpAndSettle();

      expect(find.text('SECRET42'), findsNothing);
      expect(find.text('••••••••'), findsOneWidget);
    });

    testWidgets('shows invite codes when streamer mode is disabled', (
      tester,
    ) async {
      await tester.pumpWidget(invitesHost(streamerMode: false));
      await tester.tap(find.text('Invites'));
      await tester.pumpAndSettle();

      expect(find.text('SECRET42'), findsOneWidget);
      expect(find.text('••••••••'), findsNothing);
    });
  });
}
