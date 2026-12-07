import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channelId = 'c1';
const _selfId = 'u1';

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

/// A logged-in [MessagePane] backed by [MockClient] for verifying selection,
/// hover isolation, and context menu behaviour on message rows.
class _Harness {
  _Harness(List<Map<String, String>> seed) {
    final responder = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/channels/$_channelId/messages')) {
        return http.Response(
          jsonEncode(seed.reversed.toList()), // REST returns newest-first
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final server = AccordServer.fromBaseUrl('https://accord.example.test');
    client = AccordClient(
      token: 'test-token',
      tokenType: 'Bearer',
      baseUrl: server.baseUrl,
      gatewayUrl: server.gatewayUrl,
      cdnUrl: server.cdnUrl,
      httpClient: responder,
    );
    container = ProviderContainer(
      overrides: [
        accordAuthProvider.overrideWithValue(
          AccordAuthLoggedIn(
            client: client,
            session: AccordSession(
              server: server,
              token: 'test-token',
              userId: _selfId,
              username: 'self',
            ),
          ),
        ),
        // Keeps the row/composer off the (unopened) `accord-settings` Hive box.
        settingsControllerProvider.overrideWith(_FakeSettingsController.new),
      ],
    );
  }

  late final AccordClient client;
  late final ProviderContainer container;

  Widget get app => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      // spaceId: null keeps the pane off the member/role/emoji caches; the row
      // behaviour under test doesn't depend on them.
      home: const Scaffold(
        body: MessagePane(channel: null, channelId: _channelId, spaceId: null),
      ),
    ),
  );

  /// Only the HTTP client is torn down here: the [ProviderContainer] has to
  /// outlive the widget tree, which is finalized after the test's tear-downs
  /// run (the composer saves its draft through the settings provider on
  /// dispose).
  void dispose() => client.dispose();
}

Map<String, String> _msgJson(String id, String content) => {
  'id': id,
  'channel_id': _channelId,
  'author_id': _selfId,
  'content': content,
  'timestamp': '2026-01-01T10:00:00Z',
};

/// Message bodies render as markdown, so they're [RichText], not [Text].
Finder _body(String text) => find.text(text, findRichText: true);

/// Pumps enough frames for a mocked request or a route transition to complete.
/// `pumpAndSettle` can't be used: the pane shows an indeterminate spinner while
/// the first page loads, which never settles.
Future<void> _tick(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Captures `Clipboard.setData` writes during a test and restores the channel
/// handler on teardown.
ValueNotifier<String?> _captureClipboard(WidgetTester tester) {
  final copied = ValueNotifier<String?>(null);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.value = (call.arguments as Map)['text'] as String?;
      }
      return null;
    },
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    copied.dispose();
  });
  return copied;
}

void main() {
  const desktop = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.linux,
  });

  testWidgets(
    'right-clicking selected message text opens the message menu with Copy '
    'selection on top and copies the selection while resumed',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Match a live app so focus loss when showMenu pushes a route exercises
      // SelectableRegion's focus-change selection clearing.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final copied = _captureClipboard(tester);
      final harness = _Harness([_msgJson('m1', 'select this text please')]);
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      // Drag-select the start of the message with the mouse.
      final text = _body('select this text please');
      final left = tester.getTopLeft(text) + const Offset(1, 8);
      final mouse = await tester.startGesture(
        left,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.moveTo(left + const Offset(60, 0));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();

      // Right-click the selection: Daccord's own message menu opens with
      // Copy selection at the top.
      final right = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await right.addPointer(location: left + const Offset(20, 0));
      await right.down(left + const Offset(20, 0));
      await right.up();
      await _tick(tester, frames: 4);
      expect(find.text('Copy selection'), findsOneWidget);
      expect(find.text('Add reaction'), findsOneWidget);
      expect(find.text('Reply'), findsWidgets);
      expect(
        tester.getTopLeft(find.text('Copy selection')).dy,
        lessThan(tester.getTopLeft(find.text('Add reaction')).dy),
      );

      // Moving the pointer onto the menu leaves it open.
      await right.moveTo(tester.getCenter(find.text('Copy selection')));
      await _tick(tester, frames: 4);
      expect(find.text('Copy selection'), findsOneWidget);

      await tester.tap(find.text('Copy selection'));
      await _tick(tester, frames: 4);
      expect(copied.value, startsWith('sel'));
      await right.removePointer();
    },
    variant: desktop,
  );

  testWidgets(
    'right-clicking unselected message text opens the message menu without '
    'Copy selection',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = _Harness([
        _msgJson('m1', 'plain message without selection'),
      ]);
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      final target = tester.getCenter(_body('plain message without selection'));
      final right = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await right.addPointer(location: target);
      await right.down(target);
      await right.up();
      await _tick(tester, frames: 4);

      expect(find.text('Copy selection'), findsNothing);
      expect(find.text('Add reaction'), findsOneWidget);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Reply'), findsWidgets);
      await right.removePointer();
    },
    variant: desktop,
  );

  testWidgets(
    'hovering a row toggles the action bar and gutter clock without '
    'rebuilding the message text',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = _Harness([
        _msgJson('m1', 'first message'),
        _msgJson('m2', 'grouped follow-up'),
      ]);
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      final row2 = find.byKey(const ValueKey('m2'));
      final bodyFinder = _body('grouped follow-up');
      final beforeRichText = tester.widget<RichText>(bodyFinder);
      List<double> rowOpacities() => tester
          .widgetList<Opacity>(
            find.descendant(of: row2, matching: find.byType(Opacity)),
          )
          .map((o) => o.opacity)
          .toList();

      // Grouped row has both the gutter timestamp and the inline action bar.
      expect(rowOpacities(), [0.0, 0.0]);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      await tester.pump();

      // Enter the grouped row: both hover-driven widgets appear while the
      // message body's RichText widget instance is untouched.
      await mouse.moveTo(tester.getCenter(bodyFinder));
      await tester.pump();
      expect(rowOpacities(), [1.0, 1.0]);
      expect(identical(tester.widget<RichText>(bodyFinder), beforeRichText), isTrue);

      // Leave the grouped row: both hide again without rebuilding the text.
      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      expect(rowOpacities(), [0.0, 0.0]);
      expect(identical(tester.widget<RichText>(bodyFinder), beforeRichText), isTrue);

      await mouse.removePointer();
    },
    variant: desktop,
  );

  testWidgets(
    'touch long-press on mobile portrait opens Daccord message menu',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final copied = _captureClipboard(tester);
      final harness = _Harness([_msgJson('m1', 'long press this message')]);
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      final selectable = find.byType(SelectionArea).evaluate().isNotEmpty;
      final body = _body('long press this message');
      await tester.longPressAt(tester.getTopLeft(body) + const Offset(10, 8));
      await _tick(tester, frames: 6);

      expect(find.text('Add reaction'), findsOneWidget);
      expect(find.text('Reply'), findsWidgets);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      if (!selectable) {
        expect(find.text('Copy selection'), findsNothing);
      }

      await tester.tap(find.text('Copy text'));
      await _tick(tester, frames: 4);
      expect(copied.value, 'long press this message');
    },
    variant: TargetPlatformVariant.mobile(),
  );

  testWidgets(
    'touch long-press on mobile landscape opens Daccord message menu with '
    'Copy selection',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final copied = _captureClipboard(tester);
      final harness = _Harness([_msgJson('m1', 'landscape selectable text')]);
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      expect(find.byType(SelectionArea), findsOneWidget);
      final body = _body('landscape selectable text');
      await tester.longPressAt(tester.getTopLeft(body) + const Offset(10, 8));
      await _tick(tester, frames: 6);

      expect(find.text('Copy selection'), findsOneWidget);
      expect(find.text('Add reaction'), findsOneWidget);
      expect(find.text('Reply'), findsWidgets);

      await tester.tap(find.text('Copy selection'));
      await _tick(tester, frames: 4);
      expect(copied.value, isNotNull);
      expect(copied.value, isNotEmpty);
    },
    variant: TargetPlatformVariant.mobile(),
  );
}
