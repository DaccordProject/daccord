import 'dart:convert';
import 'dart:io';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_space_settings.dart';
import 'package:bonfire/features/spaces/views/welcome_screen.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends AccordAuth {
  _SignedIn(this._state);
  final AccordAuthState _state;

  @override
  AccordAuthState build() => _state;
}

/// Keeps widget tests off Hive — disk writes inside `testWidgets` fake-async
/// zones can deadlock; Hive persistence is covered by the plain `test` group.
class _MemorySettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();

  @override
  void markWelcomeSeen(String serverKey, String spaceId) {
    final key = ServerEntityKey(serverKey, spaceId).encoded;
    if (state.seenWelcomeScreens.contains(key)) return;
    state = state.copyWith(
      seenWelcomeScreens: [...state.seenWelcomeScreens, key],
    );
  }
}

class _TestChannels extends AccordChannelsController {
  _TestChannels(this._channels);
  final List<AccordChannel> _channels;

  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => _channels;
}

class _TestMembers extends AccordMembersController {
  _TestMembers(this._members);
  final Map<String, AccordMember> _members;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      _members;
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('AccordSettings welcome screen persistence', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('welcome-screen-test');
      Hive.init(tempDir.path);
      await Hive.openBox('accord-settings');
    });

    tearDown(() async {
      await Hive.deleteBoxFromDisk('accord-settings');
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('tracks dismissed welcome screens independently per (server, space)', () {
      const base = AccordSettings();
      expect(base.isWelcomeSeen('server-a', 's1'), isFalse);
      expect(base.isWelcomeSeen('server-b', 's1'), isFalse);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(settingsControllerProvider.notifier).markWelcomeSeen(
        'server-a',
        's1',
      );

      final saved = container.read(settingsControllerProvider);
      expect(saved.isWelcomeSeen('server-a', 's1'), isTrue);
      expect(saved.isWelcomeSeen('server-b', 's1'), isFalse);
      expect(saved.isWelcomeSeen('server-a', 's2'), isFalse);

      // Re-reads from persisted Hive storage in a fresh container.
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      final restored = fresh.read(settingsControllerProvider);
      expect(restored.isWelcomeSeen('server-a', 's1'), isTrue);
      expect(restored.isWelcomeSeen('server-b', 's1'), isFalse);
    });
  });

  group('WelcomeScreenGate & WelcomeScreenDialog', () {
    testWidgets(
      'displays modal once per (server, space), opens channel, and skips when dismissed',
      (tester) async {
        var getCalls = 0;
        final serverA = AccordServer.fromBaseUrl('https://alpha.example');
        final serverB = AccordServer.fromBaseUrl('https://beta.example');
        final sessionA = AccordSession(
          server: serverA,
          token: 't-a',
          userId: 'u1',
          username: 'alice',
        );
        final sessionB = AccordSession(
          server: serverB,
          token: 't-b',
          userId: 'u1',
          username: 'alice',
        );
        final client = AccordClient(
          token: 't-a',
          baseUrl: serverA.baseUrl,
          httpClient: MockClient((request) async {
            getCalls++;
            return _json({
              'data': {
                'enabled': true,
                'description': 'Make yourself at home',
                'channels': [
                  {
                    'channel_id': 'c1',
                    'description': 'Say hello',
                    'emoji': '👋',
                  },
                ],
              },
            });
          }),
        );
        addTearDown(client.dispose);

        final container = ProviderContainer(
          overrides: [
            settingsControllerProvider.overrideWith(
              _MemorySettingsController.new,
            ),
            accordAuthProvider.overrideWith(
              () => _SignedIn(
                AccordAuthLoggedIn(client: client, session: sessionA),
              ),
            ),
            accordChannelsControllerProvider(sessionA.key, 's1').overrideWith(
              () => _TestChannels([
                AccordChannel(id: 'c1', type: 'text', name: 'general'),
              ]),
            ),
            accordChannelsControllerProvider(sessionB.key, 's1').overrideWith(
              () => _TestChannels([
                AccordChannel(id: 'c1', type: 'text', name: 'welcome'),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        container.read(connectionsControllerProvider.notifier)
          ..register(sessionA)
          ..register(sessionB)
          ..setActive(sessionA.key);
        container.read(spacesControllerProvider.notifier).setSpaces([
          AccordSpace(id: 's1', name: 'Friends'),
        ]);

        String? openedChannel;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: WelcomeScreenGate(
                  spaceId: 's1',
                  onOpenChannel: (id) => openedChannel = id,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('welcome-screen')), findsOneWidget);
        expect(find.text('Welcome to Friends!'), findsOneWidget);
        expect(find.text('Make yourself at home'), findsOneWidget);
        expect(find.text('#general'), findsOneWidget);
        expect(getCalls, 1);

        await tester.tap(find.byKey(const ValueKey('welcome-channel-c1')));
        await tester.pumpAndSettle();

        expect(openedChannel, 'c1');
        expect(find.byKey(const Key('welcome-screen')), findsNothing);
        expect(
          container
              .read(settingsControllerProvider)
              .isWelcomeSeen(sessionA.key, 's1'),
          isTrue,
        );

        // Re-mounting the gate for the same (serverA, s1) does not re-fetch.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: WelcomeScreenGate(
                  key: const ValueKey('second-mount'),
                  spaceId: 's1',
                  onOpenChannel: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('welcome-screen')), findsNothing);
        expect(getCalls, 1);

        // Switching to serverB with the same spaceId 's1' shows its screen.
        container
            .read(connectionsControllerProvider.notifier)
            .setActive(sessionB.key);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('welcome-screen')), findsOneWidget);
        expect(getCalls, 2);

        await tester.tap(find.byKey(const Key('welcome-dismiss')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('welcome-screen')), findsNothing);
        expect(
          container
              .read(settingsControllerProvider)
              .isWelcomeSeen(sessionB.key, 's1'),
          isTrue,
        );
      },
    );

    testWidgets('scrolls cleanly on narrow mobile screens without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final screen = AccordWelcomeScreen(
        enabled: true,
        description:
            'A very welcoming community space with plenty of channels to explore '
            'and friendly members ready to help newcomers get oriented.',
        channels: [
          for (var i = 1; i <= 5; i++)
            AccordWelcomeChannel(
              channelId: 'c$i',
              description: 'Recommended topic channel number $i',
              emoji: '💬',
            ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          accordChannelsControllerProvider('', 's1').overrideWith(
            () => _TestChannels([
              for (var i = 1; i <= 5; i++)
                AccordChannel(id: 'c$i', type: 'text', name: 'channel-$i'),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(spacesControllerProvider.notifier).setSpaces([
        AccordSpace(id: 's1', name: 'Mobile Community'),
      ]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        WelcomeScreenDialog(spaceId: 's1', screen: screen),
                  ),
                  child: const Text('Open welcome'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open welcome'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('welcome-screen-scroll')), findsOneWidget);
      expect(find.byKey(const Key('welcome-dismiss')), findsOneWidget);

      // Scroll down to reveal the 5th recommended channel cleanly.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('welcome-channel-c5')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('welcome-screen-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('welcome-channel-c5')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('WelcomeScreenEditor & Space Settings gating', () {
    testWidgets('loads, edits, and saves welcome screen configuration', (
      tester,
    ) async {
      Map<String, dynamic>? savedPatch;
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final session = AccordSession(
        server: server,
        token: 't',
        userId: 'u1',
        username: 'admin',
      );
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/welcome-screen')) {
            return _json({
              'data': {
                'enabled': false,
                'description': 'Old intro',
                'channels': [],
              },
            });
          }
          if (request.method == 'PATCH' &&
              request.url.path.endsWith('/welcome-screen')) {
            savedPatch = jsonDecode(request.body) as Map<String, dynamic>;
            return _json({'data': savedPatch});
          }
          return _json({'data': {}});
        }),
      );
      addTearDown(client.dispose);

      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(
            () => _SignedIn(
              AccordAuthLoggedIn(client: client, session: session),
            ),
          ),
          accordChannelsControllerProvider(session.key, 's1').overrideWith(
            () => _TestChannels([
              AccordChannel(id: 'c1', type: 'text', name: 'general'),
              AccordChannel(id: 'c2', type: 'text', name: 'help'),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(connectionsControllerProvider.notifier)
        ..register(session)
        ..setActive(session.key);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      showWelcomeScreenEditor(context, spaceId: 's1'),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('welcome-enabled')));
      await tester.enterText(
        find.byKey(const Key('welcome-description')),
        'Welcome to our space!',
      );
      await tester.tap(find.byKey(const Key('welcome-add-channel')));
      await tester.pumpAndSettle();

      // Enter emoji & channel description, and select #help in the dropdown.
      await tester.enterText(
        find.widgetWithText(TextField, 'Emoji'),
        '🎉',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Why go there'),
        'Ask questions',
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('#help').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('welcome-save')));
      await tester.pumpAndSettle();

      expect(savedPatch, {
        'enabled': true,
        'description': 'Welcome to our space!',
        'channels': [
          {
            'channel_id': 'c2',
            'description': 'Ask questions',
            'emoji': '🎉',
          },
        ],
      });
      expect(find.byType(WelcomeScreenEditor), findsNothing);
    });

    testWidgets('editor lays out cleanly on narrow mobile viewports', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final server = AccordServer.fromBaseUrl('https://chat.example');
      final session = AccordSession(
        server: server,
        token: 't',
        userId: 'u1',
        username: 'admin',
      );
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((request) async {
          return _json({
            'data': {
              'enabled': true,
              'description': 'Mobile editor test',
              'channels': [
                {'channel_id': 'c1', 'description': 'Start here', 'emoji': '👋'},
              ],
            },
          });
        }),
      );
      addTearDown(client.dispose);

      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(
            () => _SignedIn(
              AccordAuthLoggedIn(client: client, session: session),
            ),
          ),
          accordChannelsControllerProvider(session.key, 's1').overrideWith(
            () => _TestChannels([
              AccordChannel(id: 'c1', type: 'text', name: 'general'),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(connectionsControllerProvider.notifier)
        ..register(session)
        ..setActive(session.key);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      showWelcomeScreenEditor(context, spaceId: 's1'),
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('welcome-save')), findsOneWidget);
    });

    testWidgets(
      'space settings gates Welcome screen entry behind manage_space',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final server = AccordServer.fromBaseUrl('https://chat.example');
        final session = AccordSession(
          server: server,
          token: 't',
          userId: 'u2',
          username: 'member',
        );
        final client = AccordClient(
          token: 't',
          baseUrl: server.baseUrl,
          httpClient: MockClient((_) async => _json({'data': {}})),
        );
        addTearDown(client.dispose);

        Future<void> pumpSettingsWithPermissions(
          List<String> permissions,
        ) async {
          final container = ProviderContainer(
            overrides: [
              accordAuthProvider.overrideWith(
                () => _SignedIn(
                  AccordAuthLoggedIn(client: client, session: session),
                ),
              ),
              accordChannelsControllerProvider(session.key, 's1').overrideWith(
                () => _TestChannels([
                  AccordChannel(id: 'c1', type: 'text', name: 'general'),
                ]),
              ),
              accordMembersControllerProvider(session.key, 's1').overrideWith(
                () => _TestMembers({
                  'u2': AccordMember(userId: 'u2', spaceId: 's1'),
                }),
              ),
            ],
          );
          addTearDown(container.dispose);
          container.read(connectionsControllerProvider.notifier)
            ..register(session)
            ..setActive(session.key);
          container.read(spacesControllerProvider.notifier).setSpaces([
            AccordSpace(
              id: 's1',
              name: 'Test Space',
              ownerId: 'owner-1',
              roles: [
                AccordRole(
                  id: 'r0',
                  name: '@everyone',
                  position: 0,
                  permissions: permissions,
                ),
              ],
            ),
          ]);

          await tester.pumpWidget(
            UncontrolledProviderScope(
              key: UniqueKey(),
              container: container,
              child: MaterialApp(
                key: UniqueKey(),
                theme: buildAppTheme(AppThemePreset.dark),
                home: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () =>
                          showAccordSpaceSettings(context, spaceId: 's1'),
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

        await pumpSettingsWithPermissions(const []);
        expect(find.byKey(const Key('space-settings-welcome')), findsNothing);

        await pumpSettingsWithPermissions([AccordPermission.manageSpace]);
        expect(find.byKey(const Key('space-settings-welcome')), findsOneWidget);
      },
    );
  });
}
