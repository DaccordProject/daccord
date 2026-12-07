import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/views/accord_member_popout.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeBlockedUsers extends BlockedUsersController {
  @override
  Set<String> build(String serverKey) => const {};
}

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

Future<void> _mountPopoutTrigger(
  WidgetTester tester, {
  required Size surfaceSize,
  Alignment triggerAlignment = Alignment.centerLeft,
  Offset? explicitAnchor,
}) async {
  trackMemberPopoutAnchor();
  resetMemberPopoutAnchor();
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final session = AccordSession(
    server: server,
    token: 't',
    userId: 'self',
    username: 'self',
  );
  final client = AccordClient(
    token: 't',
    baseUrl: server.baseUrl,
    httpClient: MockClient((_) async => http.Response('{"data":[]}', 200)),
  );
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWithValue(
        AccordAuthLoggedIn(client: client, session: session),
      ),
      blockedUsersControllerProvider(
        session.key,
      ).overrideWith(_FakeBlockedUsers.new),
      settingsControllerProvider.overrideWith(_FakeSettings.new),
    ],
  );
  final connections = container.read(connectionsControllerProvider.notifier);
  connections.register(session);
  connections.setActive(session.key);
  container.read(spacesControllerProvider.notifier).setSpaces([
    AccordSpace(id: 's1', name: 'Test Space'),
  ]);
  final bob = AccordUser(id: 'u2', username: 'bob', displayName: 'Bob');
  container.read(accordUsersControllerProvider(session.key).notifier).upsert(
    bob,
  );
  container
      .read(accordMembersControllerProvider(session.key, 's1').notifier)
      .upsertMember(AccordMember(userId: 'u2', spaceId: 's1', user: bob));

  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() async {
    resetMemberPopoutAnchor();
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await client.dispose();
    tester.view.reset();
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(
          body: Align(
            alignment: triggerAlignment,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showAccordMemberPopout(
                    context,
                    spaceId: 's1',
                    userId: 'u2',
                    anchor: explicitAnchor,
                  ),
                  child: const Text('Bob'),
                ),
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
  testWidgets('anchors beside mouse click on desktop and stays on screen', (
    tester,
  ) async {
    await _mountPopoutTrigger(
      tester,
      surfaceSize: const Size(1280, 800),
      triggerAlignment: Alignment.centerRight,
    );

    final buttonCenter = tester.getCenter(find.text('Bob'));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(buttonCenter);
    await gesture.up();
    await tester.pumpAndSettle();

    final cardFinder = find.byKey(const Key('member-popout-anchored'));
    expect(cardFinder, findsOneWidget);
    expect(find.byKey(const Key('member-popout-dialog')), findsNothing);

    // Clicked near the right edge, so the card flips to the left of the click
    // and stays fully within the viewport bounds.
    final rect = tester.getRect(cardFinder);
    expect(rect.left, greaterThanOrEqualTo(12));
    expect(rect.right, lessThanOrEqualTo(1280 - 12));
    expect(rect.right, lessThanOrEqualTo(buttonCenter.dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens centered dialog on touch tap even on wide viewport', (
    tester,
  ) async {
    await _mountPopoutTrigger(
      tester,
      surfaceSize: const Size(1280, 800),
    );

    // Default tester.tap uses PointerDeviceKind.touch.
    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('member-popout-dialog')), findsOneWidget);
    expect(find.byKey(const Key('member-popout-anchored')), findsNothing);
  });

  testWidgets('opens centered dialog on mobile portrait even with anchor', (
    tester,
  ) async {
    await _mountPopoutTrigger(
      tester,
      surfaceSize: const Size(393, 852),
      explicitAnchor: const Offset(100, 200),
    );

    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('member-popout-dialog')), findsOneWidget);
    expect(find.byKey(const Key('member-popout-anchored')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens centered dialog on narrow window below sidebar breakpoint', (
    tester,
  ) async {
    await _mountPopoutTrigger(
      tester,
      surfaceSize: const Size(600, 400),
      explicitAnchor: const Offset(100, 100),
    );

    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('member-popout-dialog')), findsOneWidget);
    expect(find.byKey(const Key('member-popout-anchored')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
