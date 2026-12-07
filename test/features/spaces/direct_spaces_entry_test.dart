import 'dart:async';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
import 'package:bonfire/features/channels/models/open_tab.dart';
import 'package:bonfire/features/embed/embed_mode.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_discovery.dart';
import 'package:bonfire/features/spaces/views/accord_home.dart';
import 'package:bonfire/features/updates/controllers/update_controller.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _RestorableAuth extends AccordAuth {
  _RestorableAuth({
    this.sessionToRestore,
    this.clientToRestore,
    this.spaces = const [],
    this.restoreGate,
    this.throwOnRestore = false,
  });

  final AccordSession? sessionToRestore;
  final AccordClient? clientToRestore;
  final List<AccordSpace> spaces;
  final Completer<void>? restoreGate;
  final bool throwOnRestore;
  int restoreCalls = 0;

  @override
  AccordAuthState build() => const AccordAuthLoggedOut();

  @override
  Future<AccordAuthState> restoreSession() async {
    restoreCalls++;
    await restoreGate?.future;
    if (throwOnRestore) {
      throw StateError('vault unavailable');
    }
    final session = sessionToRestore;
    final liveClient = clientToRestore;
    if (session == null || liveClient == null) {
      return const AccordAuthLoggedOut();
    }
    final connections = ref.read(connectionsControllerProvider.notifier);
    connections.register(session, status: ConnectionStatus.ready);
    connections.setActive(session.key);
    connections.setSpaces(session.key, spaces, authoritative: true);
    ref.read(spacesControllerProvider.notifier).setSpaces(spaces);
    final next = AccordAuthLoggedIn(client: liveClient, session: session);
    state = next;
    return next;
  }
}

class _Settings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings(autoUpdateCheck: false);

  @override
  void setLastSelection(String serverKey, String spaceId, String channelId) {}

  @override
  void setDraft(String serverKey, String channelId, String text) {}
}

class _Tabs extends OpenTabsController {
  @override
  OpenTabsState build() => const OpenTabsState();

  @override
  void open(OpenTab tab) {
    final i = state.tabs.indexWhere((t) => t.key == tab.key);
    if (i >= 0) {
      final tabs = [...state.tabs];
      if (tabs[i].name != tab.name) tabs[i] = tabs[i].copyWith(name: tab.name);
      state = OpenTabsState(tabs: tabs, activeKey: tab.key);
      return;
    }
    state = OpenTabsState(tabs: [...state.tabs, tab], activeKey: tab.key);
  }

  @override
  void activate(String key) {
    if (key == state.activeKey) return;
    if (!state.tabs.any((t) => t.key == key)) return;
    state = state.copyWith(activeKey: key);
  }
}

class _Updates extends UpdateController {
  @override
  Future<void> maybeCheckOnStartup() async {}
}

class _FakeGateway implements GatewayConnection {
  final _messages = StreamController<String>.broadcast();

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

/// Advances frames without waiting for persistent spinners (e.g. message pane).
Future<void> _pumpFrames(WidgetTester tester, [int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  Future<
    ({
      ProviderContainer container,
      GoRouter router,
      _RestorableAuth auth,
    })
  >
  mountAt(
    WidgetTester tester,
    String initialLocation, {
    bool hasSavedSession = true,
    bool embed = false,
    Completer<void>? restoreGate,
    bool throwOnRestore = false,
  }) async {
    final session = AccordSession(
      server: AccordServer.fromBaseUrl('https://accord.example.test'),
      token: 'test-token',
      userId: 'u1',
      username: 'tester',
    );
    final space = AccordSpace(id: 's1', name: 'General');
    final gateway = _FakeGateway();
    final client = AccordClient(
      connectionFactory: (_) => gateway,
      baseUrl: session.server.baseUrl,
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/spaces/s1/channels')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'c1',
                  'space_id': 's1',
                  'name': 'general-chat',
                  'type': 'text',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{"data":[]}', 200);
      }),
    );

    late _RestorableAuth auth;
    final container = ProviderContainer(
      overrides: [
        embedModeProvider.overrideWithValue(embed),
        accordAuthProvider.overrideWith(() {
          auth = _RestorableAuth(
            sessionToRestore: hasSavedSession ? session : null,
            clientToRestore: client,
            spaces: [space],
            restoreGate: restoreGate,
            throwOnRestore: throwOnRestore,
          );
          return auth;
        }),
        settingsControllerProvider.overrideWith(_Settings.new),
        openTabsControllerProvider.overrideWith(_Tabs.new),
        updateControllerProvider.overrideWith(_Updates.new),
        accordDiscoveryBrowseProvider.overrideWithValue(
          ({required masterUrl, required query, required tag}) async =>
              RestResult.success(200, []),
        ),
      ],
    );

    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('sign-in')),
        ),
        GoRoute(
          path: '/login',
          builder: (_, _) => const Scaffold(body: Text('login-credentials')),
        ),
        GoRoute(
          path: '/spaces',
          builder: (_, state) => Scaffold(
            body: AccordHomeScreen(
              initialSpaceId: state.uri.queryParameters['space'],
              initialChannelId: state.uri.queryParameters['channel'],
              initialChannelName: state.uri.queryParameters['channelName'],
              initialMessageId: state.uri.queryParameters['message'],
            ),
          ),
        ),
      ],
    );

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      container.dispose();
      await client.dispose();
      await tester.binding.setSurfaceSize(null);
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: buildAppTheme(AppThemePreset.dark),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();

    return (container: container, router: router, auth: auth);
  }

  testWidgets(
    'restores saved session in place and opens deep-linked channel without flashing unreachable',
    (tester) async {
      final gate = Completer<void>();
      final env = await mountAt(
        tester,
        '/spaces?space=s1&channel=c1',
        restoreGate: gate,
      );

      expect(env.auth.restoreCalls, 1);
      expect(find.byType(LoadingView), findsOneWidget);
      expect(find.text('Server unreachable'), findsNothing);
      expect(find.text('sign-in'), findsNothing);

      gate.complete();
      await _pumpFrames(tester);

      expect(find.text('sign-in'), findsNothing);
      expect(find.text('Server unreachable'), findsNothing);
      expect(find.text('General'), findsWidgets);
      expect(find.text('general-chat'), findsWidgets);
      expect(
        env.container.read(openTabsControllerProvider).activeTab?.channelId,
        'c1',
      );
      expect(
        env.router.routeInformationProvider.value.uri.toString(),
        '/spaces?space=s1&channel=c1',
      );
    },
  );

  testWidgets('routes cleanly to sign-in when no saved session exists', (
    tester,
  ) async {
    final env = await mountAt(
      tester,
      '/spaces?channel=c1',
      hasSavedSession: false,
    );
    await _pumpFrames(tester);

    expect(env.auth.restoreCalls, 1);
    expect(find.text('sign-in'), findsOneWidget);
    expect(env.router.routeInformationProvider.value.uri.path, '/');
  });

  testWidgets('routes cleanly to sign-in when restoreSession throws', (
    tester,
  ) async {
    final env = await mountAt(
      tester,
      '/spaces',
      hasSavedSession: false,
      throwOnRestore: true,
    );
    await _pumpFrames(tester);

    expect(env.auth.restoreCalls, 1);
    expect(find.text('sign-in'), findsOneWidget);
    expect(env.router.routeInformationProvider.value.uri.path, '/');
  });

  testWidgets('preserves embed mode when restoring a saved session on /spaces', (
    tester,
  ) async {
    final env = await mountAt(
      tester,
      '/spaces?space=s1&channel=c1',
      embed: true,
    );
    await _pumpFrames(tester);

    expect(env.auth.restoreCalls, 1);
    expect(find.byTooltip('Switch account'), findsNothing);
    expect(find.byTooltip('Log out'), findsOneWidget);
    expect(find.text('general-chat'), findsWidgets);
    expect(env.router.routeInformationProvider.value.uri.path, '/spaces');
  });

  testWidgets('routes cleanly to sign-in in embed mode without saved session', (
    tester,
  ) async {
    final env = await mountAt(
      tester,
      '/spaces?embed=1',
      hasSavedSession: false,
      embed: true,
    );
    await _pumpFrames(tester);

    expect(env.auth.restoreCalls, 1);
    expect(find.text('sign-in'), findsOneWidget);
    expect(env.router.routeInformationProvider.value.uri.path, '/');
  });

  testWidgets(
    'does not overwrite /login if another flow redirects before restore finishes',
    (tester) async {
      final gate = Completer<void>();
      final env = await mountAt(
        tester,
        '/spaces?space=s1&channel=c1',
        hasSavedSession: false,
        restoreGate: gate,
      );

      env.router.go('/login');
      gate.complete();
      await _pumpFrames(tester);

      expect(find.text('login-credentials'), findsOneWidget);
      expect(env.router.routeInformationProvider.value.uri.path, '/login');
    },
  );
}
