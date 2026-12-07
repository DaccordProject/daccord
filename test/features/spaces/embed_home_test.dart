import 'dart:async';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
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
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Auth extends AccordAuth {
  _Auth(this.initial);
  final AccordAuthLoggedIn initial;

  @override
  AccordAuthState build() => initial;
}

class _Settings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings(autoUpdateCheck: false);
}

class _Tabs extends OpenTabsController {
  @override
  OpenTabsState build() => const OpenTabsState();
}

class _Updates extends UpdateController {
  @override
  Future<void> maybeCheckOnStartup() async {}
}

/// A gateway transport the test drives by hand: it opens at once and delivers
/// whatever frames [receive] is given.
class _FakeGateway implements GatewayConnection {
  final _messages = StreamController<String>();

  void receive(Map<String, dynamic> frame) => _messages.add(jsonEncode(frame));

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

void main() {
  late ProviderContainer container;
  late AccordClient client;
  late AccordSession session;
  late GoRouter router;
  late _FakeGateway gateway;

  Future<void> mount(
    WidgetTester tester, {
    bool isAdmin = false,
    bool spacesReady = true,
    ConnectionStatus status = ConnectionStatus.ready,
    bool failed = false,
    bool embed = false,
  }) async {
    session = AccordSession(
      server: AccordServer.fromBaseUrl('https://accord.example.test'),
      token: 'test-token',
      userId: 'operator',
      username: 'operator',
      isAdmin: isAdmin,
    );
    gateway = _FakeGateway();
    client = AccordClient(
      connectionFactory: (_) => gateway,
      baseUrl: session.server.baseUrl,
      httpClient: MockClient((_) async => http.Response('{"data":[]}', 200)),
    );
    container = ProviderContainer(
      overrides: [
        embedModeProvider.overrideWithValue(embed),
        accordAuthProvider.overrideWith(
          () => _Auth(AccordAuthLoggedIn(client: client, session: session)),
        ),
        settingsControllerProvider.overrideWith(_Settings.new),
        openTabsControllerProvider.overrideWith(_Tabs.new),
        updateControllerProvider.overrideWith(_Updates.new),
        accordDiscoveryBrowseProvider.overrideWithValue(
          ({required masterUrl, required query, required tag}) async =>
              RestResult.success(200, []),
        ),
      ],
    );
    final connections = container.read(connectionsControllerProvider.notifier);
    connections.register(session, status: status);
    connections.setActive(session.key);
    connections.setSpaces(session.key, [], authoritative: spacesReady);
    container.read(spacesControllerProvider.notifier).setSpaces([]);
    container.read(spacesLoadFailedProvider(session.key).notifier).set(failed);
    router = GoRouter(
      initialLocation: '/spaces',
      routes: [
        GoRoute(
          path: '/spaces',
          builder: (_, _) => const Scaffold(body: AccordHomeScreen()),
        ),
        GoRoute(
          path: '/admin',
          builder: (_, _) => const Scaffold(body: Text('Admin destination')),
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
  }

  testWidgets('the full app shows the space rail and user panel controls', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byTooltip('Direct messages'), findsOneWidget);
    expect(find.byTooltip('Explore public spaces'), findsOneWidget);
    expect(find.byKey(const Key('user-panel')), findsOneWidget);
    expect(find.byTooltip('User settings'), findsOneWidget);

    await tester.tap(find.text('operator'));
    await tester.pumpAndSettle();
    expect(find.text('Switch account'), findsOneWidget);
    expect(find.text('Log out'), findsOneWidget);
  });

  testWidgets('embed mode keeps only the signed-in user\'s own controls', (
    tester,
  ) async {
    await mount(tester, embed: true);
    expect(find.byTooltip('Switch account'), findsNothing);
    expect(find.byTooltip('Explore public spaces'), findsNothing);
    expect(find.byTooltip('Direct messages'), findsNothing);
    expect(find.byKey(const Key('user-panel')), findsNothing);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(find.byTooltip('Log out'), findsOneWidget);
  });
}
