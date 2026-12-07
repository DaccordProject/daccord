import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/messaging/controllers/space_stickers.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_space_settings.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Members extends AccordMembersController {
  _Members(this.members);
  final Map<String, AccordMember> members;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) => members;
}

class _Channels extends AccordChannelsController {
  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => const [];
}

class _Stickers extends SpaceStickersController {
  @override
  List<AccordSticker>? build(String serverKey, String spaceId) => const [];
}

class _Settings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

Future<void> _openSpaceSettings(
  WidgetTester tester, {
  required List<String> permissions,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final server = AccordServer.fromBaseUrl('https://chat.example');
  final client = AccordClient(token: 't', baseUrl: server.baseUrl);
  addTearDown(client.dispose);

  final space = AccordSpace(
    id: 's1',
    name: 'Test Space',
    ownerId: 'owner-1',
    roles: [
      AccordRole(
        id: 'role-everyone',
        name: '@everyone',
        position: 0,
        permissions: permissions,
      ),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accordAuthProvider.overrideWithValue(
          AccordAuthLoggedIn(
            client: client,
            session: AccordSession(
              server: server,
              token: 't',
              userId: 'member-1',
              username: 'member',
            ),
          ),
        ),
        settingsControllerProvider.overrideWith(_Settings.new),
        spacesControllerProvider.overrideWithValue([space]),
        accordMembersControllerProvider('', 's1').overrideWith(
          () => _Members({
            'member-1': AccordMember(userId: 'member-1', spaceId: 's1'),
          }),
        ),
        accordChannelsControllerProvider('', 's1').overrideWith(_Channels.new),
        spaceStickersControllerProvider('', 's1').overrideWith(_Stickers.new),
      ],
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAccordSpaceSettings(context, spaceId: 's1'),
              child: const Text('Open settings'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('Open settings'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'shows Stickers management tile when user has manage_emojis permission',
    (tester) async {
      await _openSpaceSettings(
        tester,
        permissions: const [AccordPermission.manageEmojis],
      );

      expect(find.byKey(const Key('space-settings-stickers')), findsOneWidget);
      await tester.tap(find.byKey(const Key('space-settings-stickers')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sticker-upload')), findsOneWidget);
    },
  );

  testWidgets(
    'shows Stickers management tile when user has manage_space permission',
    (tester) async {
      await _openSpaceSettings(
        tester,
        permissions: const [AccordPermission.manageSpace],
      );

      expect(find.byKey(const Key('space-settings-stickers')), findsOneWidget);
    },
  );

  testWidgets(
    'hides Stickers management tile without manage_emojis or manage_space',
    (tester) async {
      await _openSpaceSettings(
        tester,
        permissions: const [AccordPermission.sendMessages],
      );

      expect(find.byKey(const Key('space-settings-stickers')), findsNothing);
    },
  );
}
