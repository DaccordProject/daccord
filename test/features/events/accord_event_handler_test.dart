import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
import 'package:bonfire/features/channels/models/open_tab.dart';
import 'package:bonfire/features/channels/controllers/read_state.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/events/services/accord_event_handler.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/leave_space.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A [GatewayConnection] a test can push inbound frames through.
class _FakeGatewayConnection implements GatewayConnection {
  final _messages = StreamController<String>();
  void receive(Map<String, dynamic> frame) => _messages.add(jsonEncode(frame));
  Future<void> simulateClose(int code, [String reason = '']) {
    closeCode = code;
    closeReason = reason;
    return _messages.close();
  }

  @override
  Future<void> get ready => Future.value();
  @override
  Stream<String> get messages => _messages.stream;
  @override
  void sendText(String text) {}
  @override
  Future<void> close([int? code, String? reason]) => _messages.close();
  @override
  int? closeCode;
  @override
  String? closeReason;
}

/// Keeps message.create off Hive, the notification plugin and the audio
/// players — none of which exist under `flutter test`.
class _QuietSettings extends SettingsController {
  @override
  AccordSettings build() =>
      const AccordSettings(notificationsEnabled: false, soundsEnabled: false);
}

/// Seeds the blocked set without the relationship fetch.
class _FakeBlockedUsers extends BlockedUsersController {
  _FakeBlockedUsers(this.initial);

  final Set<String> initial;

  @override
  Set<String> build(String serverKey) => initial;
}

const _serverKey = 'u-self@https://accord.example.test';
final _refProvider = Provider<Ref>((ref) => ref);

class _FakeVoiceController extends VoiceController {
  _FakeVoiceController(this.initial);
  final VoiceConnection initial;
  final disconnectedChannels = <String?>[];

  @override
  VoiceConnection build() => initial;

  @override
  void handleForcedDisconnect(String? leftChannel) {
    disconnectedChannels.add(leftChannel);
    state = const VoiceConnection();
  }
}

class _FakeOpenTabs extends OpenTabsController {
  @override
  OpenTabsState build() => const OpenTabsState();

  @override
  void removeForSpace(String serverKey, String spaceId) {}
}

void main() {
  test('a gateway message.create lands in the open channel cache', () async {
    final connection = _FakeGatewayConnection();
    final client = AccordClient(
      baseUrl: 'https://accord.example.test',
      gatewayUrl: 'wss://accord.example.test/ws',
      connectionFactory: (_) => connection,
    );
    addTearDown(client.dispose);
    final container = ProviderContainer(
      overrides: [settingsControllerProvider.overrideWith(_QuietSettings.new)],
    );
    addTearDown(container.dispose);
    // Listening opens the channel, which is what lets the handler cache into it.
    final provider = accordMessagesControllerProvider(_serverKey, 'c1');
    container.listen(provider, (_, _) {});
    addTearDown(
      handleAccordEvents(
        container.read(_refProvider),
        client,
        serverKey: _serverKey,
        currentUserId: 'u-self',
        selfDomain: 'accord.example.test',
        isActive: () => true,
      ),
    );
    client.login();
    await Future<void>.delayed(Duration.zero);

    connection.receive({
      'op': GatewayOpcodes.event,
      'type': 'message.create',
      'data': {
        'id': 'm1',
        'channel_id': 'c1',
        'space_id': 's1',
        'author_id': 'u-other',
        'content': 'hello',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(container.read(provider)?.single.id, 'm1');
  });

  test('our own message reads the channel instead of highlighting it', () async {
    final connection = _FakeGatewayConnection();
    final acked = <String>[];
    final client = AccordClient(
      baseUrl: 'https://accord.example.test',
      gatewayUrl: 'wss://accord.example.test/ws',
      connectionFactory: (_) => connection,
      httpClient: MockClient((request) async {
        acked.add('${request.method} ${request.url.path} ${request.body}');
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.dispose);
    final container = ProviderContainer(
      overrides: [settingsControllerProvider.overrideWith(_QuietSettings.new)],
    );
    addTearDown(container.dispose);
    // Unread from somebody else, in a channel that is not on screen.
    container
        .read(readStateControllerProvider(_serverKey).notifier)
        .markUnread('c1', spaceId: 's1');
    addTearDown(
      handleAccordEvents(
        container.read(_refProvider),
        client,
        serverKey: _serverKey,
        currentUserId: 'u-self',
        selfDomain: 'accord.example.test',
        isActive: () => true,
      ),
    );
    client.login();
    await Future<void>.delayed(Duration.zero);

    // Federation echoes our own message back qualified to our home domain.
    connection.receive({
      'op': GatewayOpcodes.event,
      'type': 'message.create',
      'data': {
        'id': 'm7',
        'channel_id': 'c1',
        'space_id': 's1',
        'author_id': 'u-self@accord.example.test',
        'content': 'mine',
      },
    });
    await Future<void>.delayed(Duration.zero);

    final state = container.read(readStateControllerProvider(_serverKey));
    expect(state.isUnread('c1'), isFalse);
    // The ack is what stops READY's `unread` array from re-lighting the channel.
    expect(acked, contains('POST /api/v1/channels/c1/ack {"message_id":"m7"}'));
  });

  test('a blocked account never lights a DM or counts as a mention', () async {
    final connection = _FakeGatewayConnection();
    final client = AccordClient(
      baseUrl: 'https://accord.example.test',
      gatewayUrl: 'wss://accord.example.test/ws',
      connectionFactory: (_) => connection,
    );
    addTearDown(client.dispose);
    final container = ProviderContainer(
      overrides: [
        settingsControllerProvider.overrideWith(_QuietSettings.new),
        blockedUsersControllerProvider(
          _serverKey,
        ).overrideWith(() => _FakeBlockedUsers({'u-blocked'})),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(
      handleAccordEvents(
        container.read(_refProvider),
        client,
        serverKey: _serverKey,
        currentUserId: 'u-self',
        selfDomain: 'accord.example.test',
        isActive: () => true,
      ),
    );
    client.login();
    await Future<void>.delayed(Duration.zero);

    // A DM from the blocked account is dropped outright.
    connection.receive({
      'op': GatewayOpcodes.event,
      'type': 'message.create',
      'data': {
        'id': 'm1',
        'channel_id': 'dm1',
        'author_id': 'u-blocked',
        'content': 'let me in',
      },
    });
    // A space mention from them still lands, but as a plain unread.
    connection.receive({
      'op': GatewayOpcodes.event,
      'type': 'message.create',
      'data': {
        'id': 'm2',
        'channel_id': 'c1',
        'space_id': 's1',
        'author_id': 'u-blocked',
        'content': 'hey @self',
        'mentions': ['u-self'],
      },
    });
    await Future<void>.delayed(Duration.zero);

    final state = container.read(readStateControllerProvider(_serverKey));
    expect(state.isUnread('dm1'), isFalse);
    expect(state.isUnread('c1'), isTrue);
    expect(state.mentionCount('c1'), 0);
  });

  group('losing a space', () {
    late Directory tempDir;

    setUp(() async {
      // The open-tab strip persists to the settings box.
      tempDir = Directory.systemTemp.createTempSync('event-handler-test');
      Hive.init(tempDir.path);
      await Hive.openBox('accord-settings');
    });

    tearDown(() async {
      await Hive.deleteBoxFromDisk('accord-settings');
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'our own member.leave removes the space, tabs and voice states',
      () async {
        final connection = _FakeGatewayConnection();
        final client = AccordClient(
          baseUrl: 'https://accord.example.test',
          gatewayUrl: 'wss://accord.example.test/ws',
          connectionFactory: (_) => connection,
        );
        addTearDown(client.dispose);
        final container = ProviderContainer(
          overrides: [
            settingsControllerProvider.overrideWith(_QuietSettings.new),
          ],
        );
        addTearDown(container.dispose);

        final session = AccordSession(
          server: AccordServer.fromBaseUrl('https://accord.example.test'),
          token: 't',
          userId: 'u-self',
          username: 'self',
        );
        expect(session.key, _serverKey);
        final spaces = [
          AccordSpace(id: 's1', name: 'Banned from'),
          AccordSpace(id: 's2', name: 'Still in'),
        ];
        container.read(connectionsControllerProvider.notifier)
          ..register(session)
          ..setActive(_serverKey)
          ..setSpaces(_serverKey, spaces);
        final spacesCtl = container.read(spacesControllerProvider.notifier);
        for (final space in spaces) {
          spacesCtl.upsertSpace(space);
        }
        container.read(openTabsControllerProvider.notifier)
          ..open(
            const OpenTab(
              channelId: 'c2',
              spaceId: 's2',
              serverKey: _serverKey,
              name: 'general',
            ),
          )
          ..open(
            const OpenTab(
              channelId: 'c1',
              spaceId: 's1',
              serverKey: _serverKey,
              name: 'general',
            ),
          );
        container
            .read(voiceStatesControllerProvider(_serverKey).notifier)
            .upsert(
              AccordVoiceState(
                userId: 'u-other',
                spaceId: 's1',
                channelId: 'vc1',
              ),
            );

        addTearDown(
          handleAccordEvents(
            container.read(_refProvider),
            client,
            serverKey: _serverKey,
            currentUserId: 'u-self',
            selfDomain: 'accord.example.test',
            isActive: () => true,
          ),
        );
        client.login();
        await Future<void>.delayed(Duration.zero);

        List<String> railIds() => [
          for (final s
              in container.read(connectionsControllerProvider).active!.spaces)
            s.id,
        ];
        List<String> activeIds() => [
          for (final s in container.read(spacesControllerProvider)!) s.id,
        ];

        // Somebody else leaving changes nothing about our spaces.
        connection.receive({
          'op': GatewayOpcodes.event,
          'type': 'member.leave',
          'data': {'space_id': 's1', 'user_id': 'u-other'},
        });
        await Future<void>.delayed(Duration.zero);
        expect(railIds(), ['s1', 's2']);

        // Re-seed a voice participant in s1 to verify our own removal drops it.
        container
            .read(voiceStatesControllerProvider(_serverKey).notifier)
            .upsert(
              AccordVoiceState(
                userId: 'u-third',
                spaceId: 's1',
                channelId: 'vc1',
              ),
            );

        // Our own removal may echo back qualified to our home domain.
        connection.receive({
          'op': GatewayOpcodes.event,
          'type': 'member.leave',
          'data': {'space_id': 's1', 'user_id': 'u-self@accord.example.test'},
        });
        await Future<void>.delayed(Duration.zero);

        expect(railIds(), ['s2']);
        expect(activeIds(), ['s2']);
        final tabs = container.read(openTabsControllerProvider);
        expect(tabs.tabs.map((t) => t.spaceId), ['s2']);
        // The viewed tab was in the lost space, so the home screen falls back.
        expect(tabs.activeTab, isNull);
        expect(
          container.read(voiceStatesControllerProvider(_serverKey)),
          isEmpty,
        );
      },
    );
  });

  test(
    'background voice state updates and READY snapshots stay in sync and resolve profiles',
    () async {
      final connection = _FakeGatewayConnection();
      final client = AccordClient(
        baseUrl: 'https://accord.example.test',
        gatewayUrl: 'wss://accord.example.test/ws',
        connectionFactory: (_) => connection,
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/users/563453453465')) {
            return http.Response(
              jsonEncode({
                'id': '563453453465',
                'username': 'dev_user',
                'display_name': 'Dev User',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_QuietSettings.new),
        ],
      );
      addTearDown(container.dispose);

      // Background connection: user is currently viewing another server.
      addTearDown(
        handleAccordEvents(
          container.read(_refProvider),
          client,
          serverKey: _serverKey,
          currentUserId: 'u-self',
          selfDomain: 'accord.example.test',
          isActive: () => false,
        ),
      );
      client.login();
      await Future<void>.delayed(Duration.zero);

      // A participant joins Dev Talk while this server is in the background.
      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'voice.state_update',
        'data': {
          'user_id': '563453453465',
          'space_id': 's1',
          'channel_id': 'dev-talk',
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        container
            .read(voiceStatesControllerProvider(_serverKey))['dev-talk']
            ?.keys,
        ['563453453465'],
      );
      expect(
        container
            .read(accordUsersControllerProvider(_serverKey))['563453453465']
            ?.displayName,
        'Dev User',
      );

      // They leave while this server is STILL in the background: must clear.
      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'voice.state_update',
        'data': {
          'user_id': '563453453465',
          'space_id': 's1',
          'channel_id': null,
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(voiceStatesControllerProvider(_serverKey)),
        isEmpty,
      );

      // Re-add a stale user, then receive a fresh READY with empty voice_states
      // (simulating reconnect after server restart / missed leave).
      container
          .read(voiceStatesControllerProvider(_serverKey).notifier)
          .upsert(
            AccordVoiceState(
              userId: '563453453465',
              spaceId: 's1',
              channelId: 'dev-talk',
            ),
          );
      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'ready',
        'data': {
          'session_id': 'sess-2',
          'users': [
            {'id': 'u2', 'username': 'alice', 'display_name': 'Alice'},
          ],
          'voice_states': const <Object>[],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        container.read(voiceStatesControllerProvider(_serverKey)),
        isEmpty,
      );
      expect(
        container
            .read(accordUsersControllerProvider(_serverKey))['u2']
            ?.displayName,
        'Alice',
      );
    },
  );

  test(
    'gateway resume retries missing voice participant profiles and member/channel deletes prune stale voice states',
    () async {
      final connection = _FakeGatewayConnection();
      var attempts = 0;
      final client = AccordClient(
        baseUrl: 'https://accord.example.test',
        gatewayUrl: 'wss://accord.example.test/ws',
        connectionFactory: (_) => connection,
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/users/563453453465')) {
            attempts++;
            if (attempts == 1) {
              return http.Response('{"code":"unavailable"}', 503);
            }
            return http.Response(
              jsonEncode({
                'id': '563453453465',
                'username': 'recovered',
                'display_name': 'Recovered User',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('[]', 200);
        }),
      );
      addTearDown(client.dispose);
      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_QuietSettings.new),
        ],
      );
      addTearDown(container.dispose);

      addTearDown(
        handleAccordEvents(
          container.read(_refProvider),
          client,
          serverKey: _serverKey,
          currentUserId: 'u-self',
          selfDomain: 'accord.example.test',
          isActive: () => true,
        ),
      );
      client.login();
      await Future<void>.delayed(Duration.zero);

      // Seed a participant whose profile is unresolved (e.g. initial fetch failed).
      container
          .read(voiceStatesControllerProvider(_serverKey).notifier)
          .upsert(
            AccordVoiceState(
              userId: '563453453465',
              spaceId: 's1',
              channelId: 'dev-talk',
            ),
          );
      // Consume the first failing attempt so resume must trigger the retry.
      attempts = 1;
      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'resumed',
        'data': const <String, dynamic>{},
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        container
            .read(accordUsersControllerProvider(_serverKey))['563453453465']
            ?.displayName,
        'Recovered User',
      );

      // Member leaving the space clears their voice state even if no voice leave arrived.
      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'member.leave',
        'data': {'space_id': 's1', 'user_id': '563453453465'},
      });
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(voiceStatesControllerProvider(_serverKey)),
        isEmpty,
      );
    },
  );

  AccordSession testSession() => AccordSession(
    server: AccordServer.fromBaseUrl('https://accord.example.test'),
    token: 'dead-token',
    userId: 'u-self',
    username: 'Self',
  );

  test(
    '4004 disconnect verifies token and fires onUnauthorized on 401 without marking unreachable',
    () async {
      final connection = _FakeGatewayConnection();
      var getMeCalls = 0;
      var unauthorizedCalls = 0;
      final client = AccordClient(
        token: 'dead-token',
        tokenType: 'Bearer',
        baseUrl: 'https://accord.example.test',
        gatewayUrl: 'wss://accord.example.test/ws',
        connectionFactory: (_) => connection,
        onUnauthorized: () => unauthorizedCalls++,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/users/@me') {
            getMeCalls++;
            return http.Response('{"message":"Unauthorized"}', 401);
          }
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.dispose);

      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_QuietSettings.new),
        ],
      );
      addTearDown(container.dispose);
      final session = testSession();
      container
          .read(connectionsControllerProvider.notifier)
          .register(session, status: ConnectionStatus.connecting);
      addTearDown(
        handleAccordEvents(
          container.read(_refProvider),
          client,
          serverKey: session.key,
          currentUserId: session.userId,
          selfDomain: session.server.homeDomain,
          isActive: () => true,
        ),
      );
      client.login();
      await Future<void>.delayed(Duration.zero);

      await connection.simulateClose(4004, 'Authentication failed');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(getMeCalls, 1);
      expect(unauthorizedCalls, 1);
      final status = container
          .read(connectionsControllerProvider)
          .connectionFor(session.key)
          ?.status;
      expect(status, ConnectionStatus.connected);
      expect(status?.isUnreachable, isFalse);
    },
  );

  test(
    '4004 disconnect marks connection disconnected on 5xx and network errors without calling onUnauthorized',
    () async {
      for (final scenario in ['5xx', 'network']) {
        final connection = _FakeGatewayConnection();
        var getMeCalls = 0;
        var unauthorizedCalls = 0;
        final client = AccordClient(
          token: 'valid-token',
          tokenType: 'Bearer',
          baseUrl: 'https://accord.example.test',
          gatewayUrl: 'wss://accord.example.test/ws',
          connectionFactory: (_) => connection,
          onUnauthorized: () => unauthorizedCalls++,
          httpClient: MockClient((request) async {
            if (request.url.path == '/api/v1/users/@me') {
              getMeCalls++;
              if (scenario == '5xx') {
                return http.Response('{"message":"Service Unavailable"}', 503);
              }
              throw http.ClientException('Network unreachable');
            }
            return http.Response('{}', 200);
          }),
        );
        addTearDown(client.dispose);

        final container = ProviderContainer(
          overrides: [
            settingsControllerProvider.overrideWith(_QuietSettings.new),
          ],
        );
        addTearDown(container.dispose);
        final session = testSession();
        container
            .read(connectionsControllerProvider.notifier)
            .register(session, status: ConnectionStatus.connecting);
        addTearDown(
          handleAccordEvents(
            container.read(_refProvider),
            client,
            serverKey: session.key,
            currentUserId: session.userId,
            selfDomain: session.server.homeDomain,
            isActive: () => true,
          ),
        );
        client.login();
        await Future<void>.delayed(Duration.zero);

        await connection.simulateClose(4004, 'Authentication failed');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(getMeCalls, 1, reason: scenario);
        expect(unauthorizedCalls, 0, reason: scenario);
        final status = container
            .read(connectionsControllerProvider)
            .connectionFor(session.key)
            ?.status;
        expect(status, ConnectionStatus.disconnected, reason: scenario);
        expect(status?.isUnreachable, isTrue, reason: scenario);
      }
    },
  );

  test(
    'SDK giving up on INVALID_SESSION (4004) probes /users/@me once and fires onUnauthorized on 401',
    () async {
      final connections = <_FakeGatewayConnection>[];
      var getMeCalls = 0;
      var unauthorizedCalls = 0;
      final client = AccordClient(
        token: 'dead-token',
        tokenType: 'Bearer',
        baseUrl: 'https://accord.example.test',
        gatewayUrl: 'wss://accord.example.test/ws',
        sleep: (_) async {},
        connectionFactory: (_) {
          final conn = _FakeGatewayConnection();
          connections.add(conn);
          return conn;
        },
        onUnauthorized: () => unauthorizedCalls++,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/users/@me') {
            getMeCalls++;
            return http.Response('{"message":"Unauthorized"}', 401);
          }
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.dispose);

      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_QuietSettings.new),
        ],
      );
      addTearDown(container.dispose);
      final session = testSession();
      container
          .read(connectionsControllerProvider.notifier)
          .register(session, status: ConnectionStatus.connecting);
      addTearDown(
        handleAccordEvents(
          container.read(_refProvider),
          client,
          serverKey: session.key,
          currentUserId: session.userId,
          selfDomain: session.server.homeDomain,
          isActive: () => true,
        ),
      );

      client.login();
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i <= client.gateway.maxReconnectAttempts; i++) {
        connections.last.receive({
          'op': GatewayOpcodes.invalidSession,
          'data': false,
        });
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(getMeCalls, 1);
      expect(unauthorizedCalls, 1);
    },
  );

  test(
    'non-4004 disconnect marks connection disconnected immediately without probing /users/@me',
    () async {
      final connection = _FakeGatewayConnection();
      var getMeCalls = 0;
      final client = AccordClient(
        token: 'token',
        tokenType: 'Bearer',
        baseUrl: 'https://accord.example.test',
        gatewayUrl: 'wss://accord.example.test/ws',
        connectionFactory: (_) => connection,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/users/@me') getMeCalls++;
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.dispose);

      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_QuietSettings.new),
        ],
      );
      addTearDown(container.dispose);
      final session = testSession();
      container
          .read(connectionsControllerProvider.notifier)
          .register(session, status: ConnectionStatus.ready);
      addTearDown(
        handleAccordEvents(
          container.read(_refProvider),
          client,
          serverKey: session.key,
          currentUserId: session.userId,
          selfDomain: session.server.homeDomain,
          isActive: () => true,
        ),
      );
      client.login();
      await Future<void>.delayed(Duration.zero);

      await connection.simulateClose(4014, 'Disallowed intents');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(getMeCalls, 0);
      expect(
        container
            .read(connectionsControllerProvider)
            .connectionFor(session.key)
            ?.status,
        ConnectionStatus.disconnected,
      );
    },
  );

  test(
    'self member.leave disconnects active voice in that space and notifies user',
    () async {
      final connection = _FakeGatewayConnection();
      final client = AccordClient(
        token: 'token',
        tokenType: 'Bearer',
        baseUrl: 'https://accord.example.test',
        gatewayUrl: 'wss://accord.example.test/ws',
        connectionFactory: (_) => connection,
      );
      addTearDown(client.dispose);

      final notices = <String>[];
      debugOnSpaceRemovalNotice = notices.add;
      addTearDown(() => debugOnSpaceRemovalNotice = null);

      final session = testSession();
      final fakeVoice = _FakeVoiceController(
        VoiceConnection(
          channelId: 'vc-1',
          spaceId: 's1',
          serverKey: session.key,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_QuietSettings.new),
          openTabsControllerProvider.overrideWith(_FakeOpenTabs.new),
          voiceControllerProvider.overrideWith(() => fakeVoice),
        ],
      );
      addTearDown(container.dispose);

      // Instantiate voiceControllerProvider so it exists in the container.
      expect(container.read(voiceControllerProvider).isConnected, isTrue);

      final connections = container.read(
        connectionsControllerProvider.notifier,
      );
      connections.register(session, status: ConnectionStatus.ready);
      connections.setActive(session.key);
      connections.setSpaces(session.key, [
        AccordSpace(id: 's1', name: 'Alpha'),
        AccordSpace(id: 's2', name: 'Beta'),
      ]);
      container.read(spacesControllerProvider.notifier).setSpaces([
        AccordSpace(id: 's1', name: 'Alpha'),
        AccordSpace(id: 's2', name: 'Beta'),
      ]);

      addTearDown(
        handleAccordEvents(
          container.read(_refProvider),
          client,
          serverKey: session.key,
          currentUserId: session.userId,
          selfDomain: session.server.homeDomain,
          isActive: () => true,
        ),
      );
      client.login();
      await Future<void>.delayed(Duration.zero);

      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'member.leave',
        'data': {'space_id': 's1', 'user_id': session.userId},
      });
      await Future<void>.delayed(Duration.zero);

      expect(fakeVoice.disconnectedChannels, ['vc-1']);
      expect(container.read(voiceControllerProvider).isConnected, isFalse);
      expect(notices, ['You were removed from Alpha']);

      // A subsequent self member.leave for an already-forgotten space (e.g.
      // voluntary leave echo) does not show a removal notice.
      connection.receive({
        'op': GatewayOpcodes.event,
        'type': 'member.leave',
        'data': {'space_id': 's1', 'user_id': session.userId},
      });
      await Future<void>.delayed(Duration.zero);
      expect(notices, ['You were removed from Alpha']);
    },
  );
}
