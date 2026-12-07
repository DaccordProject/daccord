import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/controllers/hidden_messages.dart';
import 'package:bonfire/features/messaging/controllers/thread_replies.dart';
import 'package:bonfire/features/messaging/views/thread_view.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/models/home_layout.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _FakeHiddenMessages extends HiddenMessagesController {
  @override
  Set<String> build() => const {};
}

class _FakeBlockedUsers extends BlockedUsersController {
  @override
  Set<String> build(String serverKey) => const {};
}

class _FakeThreadReplies extends ThreadRepliesController {
  @override
  List<AccordMessage>? build(
    String serverKey,
    String channelId,
    String rootId,
  ) => const [];
}

AccordMessage _rootMessage() => AccordMessage(
  id: 'root1',
  channelId: 'c1',
  authorId: 'u2',
  content: 'Thread root body',
  timestamp: '2026-01-01T10:00:00Z',
);

Future<void> _mountHost(
  WidgetTester tester, {
  required Size surfaceSize,
  required bool attachPanel,
  required Widget Function(BuildContext context) bodyBuilder,
}) async {
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(
    token: 't',
    baseUrl: server.baseUrl,
    httpClient: MockClient((_) async => http.Response('[]', 200)),
  );
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWithValue(
        AccordAuthLoggedIn(
          client: client,
          session: AccordSession(
            server: server,
            token: 't',
            userId: 'u1',
            username: 'alice',
          ),
        ),
      ),
      settingsControllerProvider.overrideWith(_FakeSettings.new),
      hiddenMessagesControllerProvider.overrideWith(_FakeHiddenMessages.new),
      blockedUsersControllerProvider(
        '',
      ).overrideWith(_FakeBlockedUsers.new),
      threadRepliesControllerProvider(
        '',
        'c1',
        'root1',
      ).overrideWith(_FakeThreadReplies.new),
    ],
  );
  threadPanelHost.attached = attachPanel;
  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() async {
    threadPanelHost.attached = false;
    threadPanelHost.close();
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
        home: Scaffold(body: Builder(builder: bodyBuilder)),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('resolveThreadPanelWidth breakpoints', () {
    test('returns null on phone and portrait tablet widths', () {
      for (final width in [393.0, 600.0, 768.0, 820.0, 844.0, 960.0]) {
        expect(
          resolveThreadPanelWidth(
            width: width,
            channelListWidth: AccordSettings.defaultChannelListWidth,
          ),
          isNull,
          reason: 'width=$width should keep threads in a modal dialog',
        );
      }
    });

    test('caps panel width and preserves minimum message column on desktop', () {
      final desktop = resolveThreadPanelWidth(
        width: 1280,
        channelListWidth: AccordSettings.defaultChannelListWidth,
      );
      expect(desktop, kMaxThreadPanelWidth);

      // Even with a dragged-wide channel column, the message column stays at
      // least kMinMessagePaneWidth wide.
      final squeezed = resolveThreadPanelWidth(
        width: 1280,
        channelListWidth: AccordSettings.maxChannelListWidth,
      );
      expect(squeezed, isNotNull);
      expect(squeezed!, greaterThanOrEqualTo(kMinThreadPanelWidth));
      final remaining =
          1280 -
          kSpaceRailWidth -
          AccordSettings.maxChannelListWidth -
          kChannelListHandleWidth -
          squeezed;
      expect(remaining, greaterThanOrEqualTo(kMinMessagePaneWidth));
    });
  });

  group('showAccordThread responsive presentation', () {
    testWidgets('opens in side panel host on desktop when attached', (
      tester,
    ) async {
      ThreadResult? completedResult;
      var completed = false;
      await _mountHost(
        tester,
        surfaceSize: const Size(1280, 800),
        attachPanel: true,
        bodyBuilder: (context) => Row(
          children: [
            Expanded(
              child: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showAccordThread(
                      context,
                      channelId: 'c1',
                      spaceId: 's1',
                      root: _rootMessage(),
                    ).then((value) {
                      completed = true;
                      completedResult = value;
                    });
                  },
                  child: const Text('Open thread'),
                ),
              ),
            ),
            ValueListenableBuilder<ThreadPanelRequest?>(
              valueListenable: threadPanelHost,
              builder: (context, req, _) => req == null
                  ? const SizedBox.shrink()
                  : SizedBox(
                      key: const Key('side-panel-slot'),
                      width: 420,
                      child: AccordThreadPane(
                        channelId: req.channelId,
                        spaceId: req.spaceId,
                        root: req.root,
                        canManageMessages: req.canManageMessages,
                        panel: true,
                        onClose: threadPanelHost.close,
                      ),
                    ),
            ),
          ],
        ),
      );

      await tester.tap(find.text('Open thread'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('side-panel-slot')), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Thread root body', findRichText: true), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('side-panel-slot')), findsNothing);
      expect(completed, isTrue);
      expect(completedResult, isNull);
    });

    testWidgets('opens as centered modal dialog on mobile portrait', (
      tester,
    ) async {
      await _mountHost(
        tester,
        surfaceSize: const Size(393, 852),
        attachPanel: true,
        bodyBuilder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showAccordThread(
              context,
              channelId: 'c1',
              spaceId: 's1',
              root: _rootMessage(),
            ),
            child: const Text('Open thread'),
          ),
        ),
      );

      await tester.tap(find.text('Open thread'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(threadPanelHost.value, isNull);
      expect(find.text('Thread root body', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('falls back to modal dialog when opened from inside a dialog', (
      tester,
    ) async {
      await _mountHost(
        tester,
        surfaceSize: const Size(1280, 800),
        attachPanel: true,
        bodyBuilder: (context) => Center(
          child: ElevatedButton(
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (dialogCtx) => AlertDialog(
                  content: ElevatedButton(
                    onPressed: () => showAccordThread(
                      dialogCtx,
                      channelId: 'c1',
                      spaceId: 's1',
                      root: _rootMessage(),
                    ),
                    child: const Text('Inner thread'),
                  ),
                ),
              );
            },
            child: const Text('Open host dialog'),
          ),
        ),
      );

      await tester.tap(find.text('Open host dialog'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inner thread'));
      await tester.pumpAndSettle();

      expect(threadPanelHost.value, isNull);
      expect(find.byType(Dialog), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(AccordThreadPane),
        ),
        findsOneWidget,
      );
      expect(find.text('Thread root body', findRichText: true), findsOneWidget);
    });
  });
}
