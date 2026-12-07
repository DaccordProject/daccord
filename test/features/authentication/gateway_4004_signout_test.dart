import 'dart:convert';
import 'dart:io';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/authentication/repositories/accord_session_store.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/profiles/services/profile_store.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// In-memory store matching [AccordSessionStore]'s contract without touching
/// the platform credential vault.
class _MemorySessionStore extends AccordSessionStore {
  _MemorySessionStore(List<AccordSession> initial)
    : accounts = List<AccordSession>.from(initial);

  final List<AccordSession> accounts;
  final removedKeys = <String>[];
  var activeDeleted = false;

  @override
  Future<List<AccordSession>> listAccounts() async =>
      List<AccordSession>.from(accounts);

  @override
  Future<AccordSession?> readRestorableActive() async => null;

  @override
  Future<Object?> readActiveRaw() async => null;

  @override
  Future<void> persistActive(AccordSession session) async {}

  @override
  Future<void> removeAccount(String key) async {
    removedKeys.add(key);
    accounts.removeWhere((account) => account.key == key);
  }

  @override
  Future<void> deleteActive() async {
    activeDeleted = true;
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for expected condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late List<WebSocket> sockets;
  late Directory hiveRoot;
  late HttpOverrides? previousHttpOverrides;
  late int getMeStatusCode;
  late int getMeRequests;

  setUp(() async {
    // TestWidgetsFlutterBinding installs a mock HttpOverrides that returns 400
    // for all HttpClient requests; restore real loopback HTTP for this suite.
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    hiveRoot = await Directory.systemTemp.createTemp('daccord-gw-4004-');
    Hive.init(hiveRoot.path);
    await ProfileStore.bootstrap(hiveRoot.path);
    sockets = [];
    getMeStatusCode = 401;
    getMeRequests = 0;

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.add(
          jsonEncode({
            'op': GatewayOpcodes.hello,
            'data': {'heartbeat_interval': 30000},
          }),
        );
        socket.listen((raw) async {
          if (raw is! String) return;
          final frame = jsonDecode(raw);
          if (frame is Map && frame['op'] == GatewayOpcodes.identify) {
            await socket.close(4004, 'Authentication failed');
          }
        });
        return;
      }
      if (request.uri.path == '/api/v1/users/@me') {
        getMeRequests++;
        request.response
          ..statusCode = getMeStatusCode
          ..headers.contentType = ContentType.json
          ..write('{"message":"status $getMeStatusCode"}');
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
    await Hive.close();
    if (hiveRoot.existsSync()) hiveRoot.deleteSync(recursive: true);
    HttpOverrides.global = previousHttpOverrides;
  });

  AccordSession savedSession() => AccordSession(
    server: AccordServer.fromBaseUrl('http://127.0.0.1:${server.port}'),
    token: 'test-token',
    userId: 'u1',
    username: 'u1',
  );

  Future<
    ({
      ProviderContainer container,
      AccordAuth auth,
      _MemorySessionStore store,
      AccordSession session,
    })
  >
  connectActiveSession() async {
    final session = savedSession();
    final store = _MemorySessionStore([session]);
    final container = ProviderContainer(
      overrides: [
        accordAuthProvider.overrideWith(() => AccordAuth(sessionStore: store)),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(accordAuthProvider.notifier);
    await auth.ensureConnectionForBaseUrl(session.server.baseUrl);
    auth.setActiveServer(session.key);
    return (
      container: container,
      auth: auth,
      store: store,
      session: session,
    );
  }

  test(
    'gateway 4004 rejection checks /users/@me and signs out cleanly on 401',
    () async {
      getMeStatusCode = 401;
      final (:container, :auth, :store, :session) = await connectActiveSession();

      await _waitUntil(
        () => container.read(accordAuthProvider) is AccordAuthLoggedOut,
      );

      expect(getMeRequests, 1);
      expect(store.removedKeys, [session.key]);
      expect(store.activeDeleted, isTrue);
      expect(container.read(connectionsControllerProvider).connections, isEmpty);
      expect(auth.clientForKey(session.key), isNull);
    },
  );

  test(
    'gateway 4004 rejection stays logged in and marks unreachable on 5xx',
    () async {
      getMeStatusCode = 500;
      final (:container, :auth, :store, :session) = await connectActiveSession();

      await _waitUntil(
        () =>
            container
                .read(connectionsControllerProvider)
                .connectionFor(session.key)
                ?.status ==
            ConnectionStatus.disconnected,
      );

      expect(getMeRequests, 1);
      expect(container.read(accordAuthProvider), isA<AccordAuthLoggedIn>());
      expect(auth.clientForKey(session.key), isNotNull);
      expect(store.removedKeys, isEmpty);
      expect(store.activeDeleted, isFalse);
      expect(
        container
            .read(connectionsControllerProvider)
            .connectionFor(session.key)
            ?.status
            .isUnreachable,
        isTrue,
      );
    },
  );
}
