import 'dart:convert';
import 'dart:io';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/authentication/repositories/accord_session_store.dart';
import 'package:bonfire/features/authentication/utils/terms_acceptance.dart';
import 'package:bonfire/features/authentication/views/accord_login.dart';
import 'package:bonfire/features/authentication/views/auth_form.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/controllers/server_limits.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/server/models/accord_server_limits.dart';
import 'package:bonfire/features/server/services/deep_link_navigation.dart';
import 'package:bonfire/features/server/utils/server_uri.dart';
import 'package:bonfire/features/server/views/add_server_dialog.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _EmptyStore extends AccordSessionStore {
  @override
  Future<List<AccordSession>> listAccounts() async => const [];

  @override
  Future<AccordSession?> readRestorableActive() async => null;
}

class _RecordedRegisterCall {
  const _RecordedRegisterCall({
    required this.server,
    required this.username,
    required this.password,
    this.displayName,
    this.inviteCode,
  });

  final AccordServer server;
  final String username;
  final String password;
  final String? displayName;
  final String? inviteCode;
}

class _FakeRegisterAuth extends AccordAuth {
  _FakeRegisterAuth({
    this.policy,
    this.registerError,
    this.completeWithSession,
    this.targetClient,
  }) : super(sessionStore: _EmptyStore());

  final String? policy;
  String? registerError;
  final AccordSession? completeWithSession;
  final AccordClient? targetClient;

  final List<_RecordedRegisterCall> registerCalls = [];
  final List<String?> joinedInvites = [];
  String? activatedKey;

  @override
  AccordAuthState build() => const AccordAuthLoggedOut();

  @override
  Future<AccordAuthState> restoreSession() async => state;

  @override
  Future<String?> fetchRegistrationPolicy(AccordServer server) async => policy;

  @override
  Future<({Map<String, dynamic>? settings, String? error, int statusCode})>
  fetchServerSettings(AccordServer server) async =>
      (settings: null, error: 'Unauthorized', statusCode: 401);

  @override
  Future<String?> ensureConnectionForBaseUrl(String baseUrl) async => null;

  @override
  String? keyForBaseUrl(String baseUrl) {
    final session = completeWithSession;
    if (session != null &&
        AccordServer.sameEndpoint(session.server.baseUrl, baseUrl)) {
      return session.key;
    }
    return null;
  }

  @override
  AccordClient? clientForKey(String key) {
    if (completeWithSession != null && key == completeWithSession!.key) {
      return targetClient;
    }
    return null;
  }

  @override
  void setActiveServer(String key) {
    activatedKey = key;
  }

  @override
  Future<AccordAuthState> registerWithCredentials({
    required AccordServer server,
    required String username,
    required String password,
    String? displayName,
    String? inviteCode,
  }) async {
    registerCalls.add(
      _RecordedRegisterCall(
        server: server,
        username: username,
        password: password,
        displayName: displayName,
        inviteCode: inviteCode,
      ),
    );
    if (registerError != null) {
      state = AccordAuthFailed(registerError!);
      return state;
    }
    final session = completeWithSession;
    final client = targetClient;
    if (session != null && client != null) {
      ref
          .read(connectionsControllerProvider.notifier)
          .register(session, status: ConnectionStatus.ready);
      state = AccordAuthLoggedIn(client: client, session: session);
    }
    return state;
  }

  @override
  Future<AddServerOutcome> addServerWithRegister({
    required AccordServer server,
    required String username,
    required String password,
    String? displayName,
    String? inviteCode,
  }) async {
    registerCalls.add(
      _RecordedRegisterCall(
        server: server,
        username: username,
        password: password,
        displayName: displayName,
        inviteCode: inviteCode,
      ),
    );
    if (registerError != null) {
      return AddServerOutcome.error(registerError!);
    }
    final session = completeWithSession;
    if (session != null) {
      ref
          .read(connectionsControllerProvider.notifier)
          .register(session, status: ConnectionStatus.ready);
    }
    return AddServerOutcome.ok();
  }

  @override
  Future<({String? spaceId, String? channelId, String? error})>
  joinOnConnection(String key, {String? spaceId, String? invite}) async {
    joinedInvites.add(invite);
    if (targetClient != null) {
      return super.joinOnConnection(key, spaceId: spaceId, invite: invite);
    }
    return (spaceId: 'joined-space', channelId: 'chan-42', error: null);
  }
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

void main() {
  late Directory hiveDir;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('daccord_invite_reg_');
    Hive.init(hiveDir.path);
    await Hive.openBox('accord-session');
    await Hive.openBox('auth');
    await recordAppTermsAcceptance();
  });

  tearDownAll(() async {
    await Hive.close();
    if (hiveDir.existsSync()) {
      await hiveDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await Hive.box('accord-session').clear();
    await recordAppTermsAcceptance();
  });

  group('buildRegisterPayload', () {
    test('omits invite_code when null or blank', () {
      final nullPayload = buildRegisterPayload(
        username: 'alice',
        password: 'password123',
      );
      expect(nullPayload.containsKey('invite_code'), isFalse);
      expect(nullPayload['display_name'], 'alice');

      final blankPayload = buildRegisterPayload(
        username: 'alice',
        password: 'password123',
        displayName: '  Alice  ',
        inviteCode: '   ',
      );
      expect(blankPayload.containsKey('invite_code'), isFalse);
      expect(blankPayload['display_name'], 'Alice');
    });

    test('trims and includes invite_code when present', () {
      final payload = buildRegisterPayload(
        username: 'alice',
        password: 'password123',
        inviteCode: '  AbCd1234  ',
      );
      expect(payload['invite_code'], 'AbCd1234');
    });
  });

  group('ServerUri.extractInviteCode', () {
    test('extracts from bare codes and all supported invite URL shapes', () {
      expect(ServerUri.extractInviteCode('  '), isNull);
      expect(ServerUri.extractInviteCode('  AbCd1234  '), 'AbCd1234');
      expect(
        ServerUri.extractInviteCode(
          'daccord://invite/AbCd1234@chat.example.com',
        ),
        'AbCd1234',
      );
      expect(
        ServerUri.extractInviteCode(
          'https://www.daccord.gg/open/invite/AbCd1234@chat.example.com',
        ),
        'AbCd1234',
      );
      expect(
        ServerUri.extractInviteCode('https://chat.example.com/invite/AbCd1234'),
        'AbCd1234',
      );
      expect(
        ServerUri.extractInviteCode(
          'https://daccord.gg/chat/?connect=chat.example.com/general&invite=AbCd1234',
        ),
        'AbCd1234',
      );
      expect(
        ServerUri.extractInviteCode('chat.example.com?invite=AbCd1234'),
        'AbCd1234',
      );
    });

    test('parseServerUrl recognizes HTTP invite landing URLs', () {
      final parsed = ServerUri.parseServerUrl(
        'https://chat.example.com/invite/AbCd1234',
      );
      expect(parsed, isNotNull);
      expect(parsed!.server?.baseUrl, 'https://chat.example.com');
      expect(parsed.invite, 'AbCd1234');

      final ipv6 = ServerUri.parseServerUrl(
        'http://[::1]:8080/invite/AbCd1234',
      );
      expect(ipv6, isNotNull);
      expect(ipv6!.server?.baseUrl, 'http://[::1]:8080');
      expect(ipv6.invite, 'AbCd1234');

      expect(
        ServerUri.parseServerUrl(
          'https://evil@chat.example.com/invite/AbCd1234',
        )?.invite,
        isNull,
      );
    });
  });

  group('joinOnConnection channel-scoped invite landing', () {
    test('preserves channel_id from accepted invite response', () async {
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final session = AccordSession(
        server: server,
        token: 'tok',
        userId: 'u1',
        username: 'alice',
      );
      final client = AccordClient(
        baseUrl: server.baseUrl,
        token: session.token,
        httpClient: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/invites/CH123456/accept')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'code': 'CH123456',
                  'space_id': 'space-9',
                  'channel_id': 'chan-42',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/spaces/space-9')) {
            return http.Response(
              jsonEncode({
                'data': {'id': 'space-9', 'name': 'Private'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.dispose);

      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(
            () => _FakeRegisterAuth(
              completeWithSession: session,
              targetClient: client,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(connectionsControllerProvider.notifier).register(session);
      final outcome = await container
          .read(accordAuthProvider.notifier)
          .joinOnConnection(session.key, invite: 'CH123456');

      expect(outcome.error, isNull);
      expect(outcome.spaceId, 'space-9');
      expect(outcome.channelId, 'chan-42');
    });
  });

  group('AccordLoginScreen invite registration', () {
    testWidgets('pending invite link pre-fills and submits invite_code', (
      tester,
    ) async {
      final server = AccordServer.fromBaseUrl('https://chat.example');
      late _FakeRegisterAuth auth;
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(() {
            auth = _FakeRegisterAuth(policy: 'invite_only');
            return auth;
          }),
        ],
      );
      addTearDown(container.dispose);

      container
          .read(pendingServerJoinProvider.notifier)
          .hold(
            ServerUri.parseDeepLink('daccord://invite/LINK1234@chat.example')!,
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const Scaffold(
              body: AccordLoginScreen(
                initialMode: AuthMode.register,
                startOnCredentials: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Invite code field is visible and pre-populated with LINK1234.
      expect(_field('Invite code'), findsOneWidget);
      final inviteField = tester.widget<TextField>(_field('Invite code'));
      expect(inviteField.controller?.text, 'LINK1234');

      await tester.enterText(_field('Username'), 'newuser');
      await tester.enterText(_field('Password'), 'securepassword123');
      await tester.ensureVisible(
        find.widgetWithText(ElevatedButton, 'Register'),
      );
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ElevatedButton, 'Register'));
        await Hive.box('accord-session').flush();
      });
      await tester.pumpAndSettle();

      expect(auth.registerCalls, hasLength(1));
      expect(auth.registerCalls.single.server.baseUrl, server.baseUrl);
      expect(auth.registerCalls.single.inviteCode, 'LINK1234');
    });

    testWidgets(
      'pasting a full invite URL extracts the code and submits invite_code',
      (tester) async {
        late _FakeRegisterAuth auth;
        final container = ProviderContainer(
          overrides: [
            accordAuthProvider.overrideWith(() {
              auth = _FakeRegisterAuth(policy: 'open');
              return auth;
            }),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(
                body: AccordLoginScreen(
                  initialMode: AuthMode.register,
                  startOnCredentials: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(_field('Server URL'), 'https://chat.example');
        await tester.enterText(_field('Username'), 'newuser');
        await tester.enterText(_field('Password'), 'securepassword123');

        // Reveal the optional invite field and paste a full invite URL.
        await tester.ensureVisible(find.text('Have an invite code?'));
        await tester.tap(find.text('Have an invite code?'));
        await tester.pumpAndSettle();
        await tester.enterText(
          _field('Invite code (optional)'),
          'https://chat.example/invite/URL99999',
        );

        await tester.ensureVisible(
          find.widgetWithText(ElevatedButton, 'Register'),
        );
        await tester.runAsync(() async {
          await tester.tap(find.widgetWithText(ElevatedButton, 'Register'));
          await Hive.box('accord-session').flush();
        });
        await tester.pumpAndSettle();

        expect(auth.registerCalls, hasLength(1));
        expect(auth.registerCalls.single.inviteCode, 'URL99999');
        expect(container.read(pendingServerJoinProvider)?.invite, 'URL99999');
      },
    );

    testWidgets(
      'receiving "registration requires an invitation" reveals invite field',
      (tester) async {
        late _FakeRegisterAuth auth;
        final container = ProviderContainer(
          overrides: [
            accordAuthProvider.overrideWith(() {
              auth = _FakeRegisterAuth(
                policy: null,
                registerError: 'registration requires an invitation',
              );
              return auth;
            }),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(
                body: AccordLoginScreen(
                  initialMode: AuthMode.register,
                  startOnCredentials: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(_field('Invite code (optional)'), findsNothing);

        await tester.enterText(_field('Server URL'), 'https://chat.example');
        await tester.enterText(_field('Username'), 'newuser');
        await tester.enterText(_field('Password'), 'securepassword123');
        await tester.ensureVisible(
          find.widgetWithText(ElevatedButton, 'Register'),
        );
        await tester.runAsync(() async {
          await tester.tap(find.widgetWithText(ElevatedButton, 'Register'));
          await Hive.box('accord-session').flush();
        });
        await tester.pumpAndSettle();

        expect(
          find.text('registration requires an invitation'),
          findsOneWidget,
        );
        expect(_field('Invite code (optional)'), findsOneWidget);
      },
    );

    testWidgets('closed registration policy disables the Register tab', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(
            () => _FakeRegisterAuth(policy: 'closed'),
          ),
        ],
      );
      addTearDown(container.dispose);

      container
          .read(pendingServerJoinProvider.notifier)
          .hold(ServerUri.parseServerUrl('https://chat.example')!);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const Scaffold(
              body: AccordLoginScreen(
                initialMode: AuthMode.signIn,
                startOnCredentials: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tapping Register does not switch out of Sign In when closed.
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ElevatedButton, 'Log In'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Register'), findsNothing);
    });
  });

  group('AddServerDialog invite registration', () {
    testWidgets(
      'invite link pre-fills invite code and submits it on registration',
      (tester) async {
        final server = AccordServer.fromBaseUrl('https://chat.example');
        final session = AccordSession(
          server: server,
          token: 'tok',
          userId: 'u1',
          username: 'newuser',
        );
        late _FakeRegisterAuth auth;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWith(() {
                auth = _FakeRegisterAuth(
                  policy: 'invite_only',
                  completeWithSession: session,
                );
                return auth;
              }),
              serverLimitsControllerProvider.overrideWithValue(
                AccordServerLimits.fallback,
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showAddServerDialog(
                      context,
                      initialUrl: 'daccord://invite/DLG12345@chat.example',
                      autoConnect: true,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        final container = ProviderScope.containerOf(
          tester.element(find.text('Open')),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Switch to Register tab inside the dialog.
        await tester.tap(find.text('Register'));
        await tester.pumpAndSettle();

        expect(_field('Invite code'), findsOneWidget);
        final inviteField = tester.widget<TextField>(_field('Invite code'));
        expect(inviteField.controller?.text, 'DLG12345');

        await tester.enterText(_field('Username'), 'newuser');
        await tester.enterText(_field('Password'), 'securepassword123');
        await tester.tap(find.widgetWithText(FilledButton, 'Register'));
        await tester.pumpAndSettle();

        expect(auth.registerCalls, hasLength(1));
        expect(auth.registerCalls.single.inviteCode, 'DLG12345');
        expect(auth.joinedInvites, ['DLG12345']);
        final dest = container.read(pendingDeepLinkProvider);
        expect(dest?.spaceId, 'joined-space');
        expect(dest?.channelId, 'chan-42');
      },
    );

    testWidgets(
      'receiving "registration requires an invitation" reveals invite field and accepts pasted link',
      (tester) async {
        final server = AccordServer.fromBaseUrl('https://chat.example');
        final session = AccordSession(
          server: server,
          token: 'tok',
          userId: 'u1',
          username: 'newuser',
        );
        late _FakeRegisterAuth auth;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWith(() {
                auth = _FakeRegisterAuth(
                  policy: null,
                  registerError: 'registration requires an invitation',
                  completeWithSession: session,
                );
                return auth;
              }),
              serverLimitsControllerProvider.overrideWithValue(
                AccordServerLimits.fallback,
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showAddServerDialog(
                      context,
                      initialUrl: 'https://chat.example',
                      autoConnect: true,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Register'));
        await tester.pumpAndSettle();

        expect(_field('Invite code (optional)'), findsNothing);

        await tester.enterText(_field('Username'), 'newuser');
        await tester.enterText(_field('Password'), 'securepassword123');
        await tester.tap(find.widgetWithText(FilledButton, 'Register'));
        await tester.pumpAndSettle();

        expect(
          find.text('registration requires an invitation'),
          findsOneWidget,
        );
        expect(_field('Invite code (optional)'), findsOneWidget);

        // Now paste a full invite link and retry.
        auth.registerError = null;
        await tester.enterText(
          _field('Invite code (optional)'),
          'daccord://invite/PASTED77@chat.example',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Register'));
        await tester.pumpAndSettle();

        expect(auth.registerCalls, hasLength(2));
        expect(auth.registerCalls.last.inviteCode, 'PASTED77');
        expect(auth.joinedInvites, ['PASTED77']);
      },
    );
  });
}
