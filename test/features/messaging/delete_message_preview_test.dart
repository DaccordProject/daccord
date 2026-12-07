import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/utils/message_display.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

const _desktopPlatforms = TargetPlatformVariant({
  TargetPlatform.linux,
  TargetPlatform.macOS,
  TargetPlatform.windows,
});

const _touchPlatforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Future<void> _tick(WidgetTester tester, {int frames = 10}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openPreviewDialog(
  WidgetTester tester, {
  required AccordMessage message,
  required String authorName,
  required String timestamp,
  Size? surfaceSize,
}) async {
  if (surfaceSize != null) {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () {
                showDeleteMessageDialog(
                  context,
                  message: message,
                  authorName: authorName,
                  timestamp: timestamp,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

({List<String> requests, Widget app, VoidCallback dispose}) _buildPane({
  String content = 'hello **world**',
}) {
  final requests = <String>[];
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(
    token: 'test-token',
    tokenType: 'Bearer',
    baseUrl: server.baseUrl,
    gatewayUrl: server.gatewayUrl,
    cdnUrl: server.cdnUrl,
    httpClient: MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'GET' &&
          request.url.path.endsWith('/channels/c1/messages')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'm1',
              'channel_id': 'c1',
              'author_id': 'u1',
              'content': content,
              'timestamp': '2026-06-05T14:30:00Z',
            },
          ]),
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
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWithValue(
        AccordAuthLoggedIn(
          client: client,
          session: AccordSession(
            server: server,
            token: 'test-token',
            userId: 'u1',
            username: 'self',
          ),
        ),
      ),
      settingsControllerProvider.overrideWith(_FakeSettings.new),
    ],
  );
  final app = UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: const Scaffold(
        body: MessagePane(channel: null, channelId: 'c1', spaceId: null),
      ),
    ),
  );
  return (requests: requests, app: app, dispose: client.dispose);
}

void main() {
  group('plainMessagePreview', () {
    test('drops inline markdown markers', () {
      expect(
        plainMessagePreview('Hello **bold** _italic_ ~~strike~~ `code`'),
        'Hello bold italic strike code',
      );
    });

    test('turns known shortcodes into emoji and keeps unknown ones', () {
      expect(plainMessagePreview(':smile: hi :nope_nope:'), '😄 hi :nope_nope:');
    });

    test('flattens headings, quotes, masked links and code fences', () {
      expect(
        plainMessagePreview(
          '# Heading\n> quote\n[link](https://a.b) ```dart\nx()```',
        ),
        'Heading quote link x()',
      );
    });

    test('masks single-line and multiline spoilers', () {
      expect(plainMessagePreview('secret ||hidden||'), 'secret (spoiler)');
      expect(
        plainMessagePreview('line ||one\ntwo|| end'),
        'line (spoiler) end',
      );
    });
  });

  test('isDesktopDeletePlatform distinguishes desktop from touch', () {
    expect(isDesktopDeletePlatform(TargetPlatform.linux), isTrue);
    expect(isDesktopDeletePlatform(TargetPlatform.macOS), isTrue);
    expect(isDesktopDeletePlatform(TargetPlatform.windows), isTrue);
    expect(isDesktopDeletePlatform(TargetPlatform.android), isFalse);
    expect(isDesktopDeletePlatform(TargetPlatform.iOS), isFalse);
    expect(isDesktopDeletePlatform(TargetPlatform.fuchsia), isFalse);
  });

  testWidgets(
    'desktop delete dialog shows message preview and Shift-skip tip',
    (tester) async {
      bool? confirmed;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  confirmed = await showDeleteMessageDialog(
                    context,
                    message: AccordMessage(
                      id: 'm1',
                      content: 'Delete **this** ||secret|| :smile:',
                    ),
                    authorName: 'Alice',
                    timestamp: 'Friday, 5 June 2026 at 14:30',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Message'), findsOneWidget);
      expect(
        find.text('Are you sure you want to delete this message?'),
        findsOneWidget,
      );
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Friday, 5 June 2026 at 14:30'), findsOneWidget);
      expect(find.text('Delete this (spoiler) 😄'), findsOneWidget);
      expect(find.textContaining('hold Shift'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(confirmed, isFalse);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(confirmed, isTrue);
    },
    variant: _desktopPlatforms,
  );

  testWidgets(
    'mobile touch delete dialog omits Shift tip and fits narrow screens',
    (tester) async {
      await _openPreviewDialog(
        tester,
        message: AccordMessage(
          id: 'm1',
          content: List.filled(20, 'Long touch message preview text').join(' '),
        ),
        authorName: 'Bob',
        timestamp: 'Friday, 5 June 2026 at 14:30',
        surfaceSize: const Size(360, 640),
      );

      expect(find.text('Delete Message'), findsOneWidget);
      expect(
        find.text('Are you sure you want to delete this message?'),
        findsOneWidget,
      );
      expect(find.text('Bob'), findsOneWidget);
      expect(
        find.text('This message will be permanently deleted.'),
        findsOneWidget,
      );
      expect(find.textContaining('hold Shift'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _touchPlatforms,
  );

  testWidgets(
    'delete preview falls back for attachment-only and empty messages',
    (tester) async {
      await _openPreviewDialog(
        tester,
        message: AccordMessage(
          id: 'm1',
          content: '',
          attachments: [AccordAttachment(id: 'a1', filename: 'photo.png')],
        ),
        authorName: 'Alice',
        timestamp: '',
      );
      expect(find.text('(attachment)'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      await _openPreviewDialog(
        tester,
        message: AccordMessage(
          id: 'm2',
          content: '',
          attachments: [
            AccordAttachment(id: 'a1', filename: 'one.png'),
            AccordAttachment(id: 'a2', filename: 'two.png'),
          ],
        ),
        authorName: 'Alice',
        timestamp: '',
      );
      expect(find.text('(2 attachments)'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      await _openPreviewDialog(
        tester,
        message: AccordMessage(id: 'm3', content: '   '),
        authorName: 'Alice',
        timestamp: '',
      );
      expect(find.text('(no text)'), findsOneWidget);
    },
  );

  testWidgets(
    'Shift+Delete skips confirmation on desktop',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final harness = _buildPane(content: 'delete me quickly');
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      final row = find.byKey(const ValueKey('m1'));
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Message actions')),
      );
      await _tick(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Delete'));
        await _tick(tester);
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }

      expect(find.text('Delete Message'), findsNothing);
      expect(
        harness.requests,
        contains('DELETE /api/v1/channels/c1/messages/m1'),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'touch devices always confirm delete even if Shift is held',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final harness = _buildPane(content: 'confirm on mobile');
      addTearDown(harness.dispose);
      await tester.pumpWidget(harness.app);
      await _tick(tester);

      await tester.longPress(find.text('confirm on mobile', findRichText: true));
      await _tick(tester);

      await tester.ensureVisible(find.text('Delete'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      try {
        await tester.tap(find.text('Delete'));
        await _tick(tester);
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }

      expect(find.text('Delete Message'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('delete-message-preview')),
          matching: find.text('confirm on mobile'),
        ),
        findsOneWidget,
      );
      expect(
        harness.requests.where((r) => r.startsWith('DELETE')),
        isEmpty,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
