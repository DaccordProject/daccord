import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/user/views/user_panel.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeVoice extends VoiceController {
  @override
  VoiceConnection build() => const VoiceConnection();

  @override
  void toggleMute() => state = state.copyWith(selfMute: !state.selfMute);

  @override
  void toggleDeafen() => state = state.copyWith(selfDeaf: !state.selfDeaf);
}

Future<void> _pumpPanel(
  WidgetTester tester, {
  String username = 'alice',
  double width = 240,
  VoidCallback? onOpenSettings,
  VoidCallback? onSwitchAccount,
  VoidCallback? onLogout,
}) async {
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(token: 't', baseUrl: server.baseUrl);
  addTearDown(client.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accordAuthProvider.overrideWithValue(
          AccordAuthLoggedIn(
            client: client,
            session: AccordSession(
              server: server,
              token: 't',
              userId: 'u1',
              username: username,
            ),
          ),
        ),
        voiceControllerProvider.overrideWith(_FakeVoice.new),
      ],
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: width,
              child: UserPanel(
                onOpenSettings: onOpenSettings ?? () {},
                onSwitchAccount: onSwitchAccount,
                onLogout: onLogout ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'shows signed-in username (not raw id), toggles mute/deafen and opens settings',
    (tester) async {
      var settings = 0;
      await _pumpPanel(
        tester,
        onOpenSettings: () => settings++,
        onSwitchAccount: () {},
      );

      // Even before the users cache hydrates, the signed-in username is shown.
      expect(find.text('alice'), findsOneWidget);
      expect(find.text('u1'), findsNothing);
      expect(find.byIcon(Icons.mic), findsOneWidget);
      expect(find.byIcon(Icons.headset), findsOneWidget);

      await tester.tap(find.byKey(const Key('user-panel-mute')));
      await tester.pump();
      expect(find.byIcon(Icons.mic_off), findsOneWidget);

      await tester.tap(find.byKey(const Key('user-panel-deafen')));
      await tester.pump();
      expect(find.byIcon(Icons.headset_off), findsOneWidget);

      await tester.tap(find.byKey(const Key('user-panel-settings')));
      expect(settings, 1);
    },
  );

  testWidgets('status menu exposes Switch account and Log out callbacks', (
    tester,
  ) async {
    var switched = 0;
    var loggedOut = 0;
    await _pumpPanel(
      tester,
      onSwitchAccount: () => switched++,
      onLogout: () => loggedOut++,
    );

    await tester.tap(find.text('alice'));
    await tester.pumpAndSettle();
    expect(find.text('Switch account'), findsOneWidget);
    expect(find.text('Log out'), findsOneWidget);

    await tester.tap(find.text('Switch account'));
    await tester.pumpAndSettle();
    expect(switched, 1);

    await tester.tap(find.text('alice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(loggedOut, 1);
  });

  testWidgets(
    'lays out cleanly without overflow at minimum column and mobile drawer widths',
    (tester) async {
      for (final width in [180.0, 220.0]) {
        await _pumpPanel(
          tester,
          username: 'a_very_long_username_that_must_ellipsize',
          width: width,
          onSwitchAccount: () {},
        );
        expect(find.byKey(const Key('user-panel')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'overflow at $width px');
      }
    },
  );
}
