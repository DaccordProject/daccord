import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/views/box/accord_message_content.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/messaging/views/pinned_messages.dart';
import 'package:bonfire/features/messaging/views/thread_view.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/utils/message_time.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channelId = 'c1';
const _authorId = 'author';
const _selfId = 'self';
const _jsonHeaders = {'content-type': 'application/json'};

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _Harness {
  _Harness({
    required List<AccordMessage> history,
    required List<AccordMessage> pins,
    Map<String, AccordMessage> fetchById = const {},
  }) {
    final server = AccordServer.fromBaseUrl('https://accord.example.test');
    client = AccordClient(
      token: 'test-token',
      tokenType: 'Bearer',
      baseUrl: server.baseUrl,
      gatewayUrl: server.gatewayUrl,
      cdnUrl: server.cdnUrl,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/users/$_authorId')) {
          return http.Response(
            jsonEncode({'id': _authorId, 'username': 'xvi'}),
            200,
            headers: _jsonHeaders,
          );
        }
        if (path.endsWith('/channels/$_channelId/messages')) {
          // REST returns newest-first.
          return http.Response(
            jsonEncode(history.reversed.map((m) => m.toJson()).toList()),
            200,
            headers: _jsonHeaders,
          );
        }
        if (path.endsWith('/channels/$_channelId/pins')) {
          return http.Response(
            jsonEncode(pins.map((m) => m.toJson()).toList()),
            200,
            headers: _jsonHeaders,
          );
        }
        for (final entry in fetchById.entries) {
          if (path.endsWith('/channels/$_channelId/messages/${entry.key}')) {
            return http.Response(
              jsonEncode(entry.value.toJson()),
              200,
              headers: _jsonHeaders,
            );
          }
        }
        return http.Response('[]', 200, headers: _jsonHeaders);
      }),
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
        settingsControllerProvider.overrideWith(_FakeSettingsController.new),
      ],
    );
  }

  late final AccordClient client;
  late final ProviderContainer container;

  Widget app(Widget body) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(body: body),
    ),
  );

  Widget pane({String? spaceId}) =>
      app(MessagePane(channel: null, channelId: _channelId, spaceId: spaceId));

  void rename(String name) {
    container
        .read(accordUsersControllerProvider('').notifier)
        .upsert(AccordUser(id: _authorId, username: 'xvi', displayName: name));
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    client.dispose();
  }
}

Future<void> _tick(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

bool _hasRowHighlight(WidgetTester tester, String messageId) {
  final rowFinder = find.byKey(ValueKey(messageId));
  final themeColors = BonfireThemeExtension.of(tester.element(rowFinder));
  final highlightColor = themeColors.primary.withValues(alpha: 0.22);
  final containers = tester.widgetList<Container>(
    find.descendant(of: rowFinder, matching: find.byType(Container)),
  );
  return containers.any((container) {
    final dec = container.decoration;
    return dec is BoxDecoration && dec.color == highlightColor;
  });
}

void main() {
  testWidgets(
    'pin system messages render author literally and Jump scrolls/highlights target',
    (tester) async {
      final target = AccordMessage(
        id: 'm1',
        channelId: _channelId,
        authorId: _authorId,
        content: 'Important rule',
        pinned: true,
        timestamp: '2026-06-05T14:00:00Z',
      );
      final pinNotice = AccordMessage(
        id: 'pin1',
        channelId: _channelId,
        authorId: _authorId,
        type: 'pin',
        content: '',
        replyTo: 'm1',
        timestamp: '2026-06-05T14:05:00Z',
      );
      final legacyPinNotice = AccordMessage(
        id: 'pin2',
        channelId: _channelId,
        authorId: _authorId,
        type: 'channel_pinned_message',
        content: 'legacy body',
        timestamp: '2026-06-05T14:06:00Z',
      );
      final harness = _Harness(
        history: [target, pinNotice, legacyPinNotice],
        pins: [target],
      );
      addTearDown(() => harness.dispose(tester));

      await tester.pumpWidget(harness.pane());
      await _tick(tester);

      expect(
        find.text('xvi pinned a message to this channel.'),
        findsNWidgets(2),
      );
      expect(find.text('legacy body', findRichText: true), findsNothing);
      expect(find.text('Jump'), findsOneWidget);

      // Profile names with Markdown tokens remain literal text.
      harness.rename('**Alladinz** @everyone');
      await _tick(tester);
      expect(
        find.text('**Alladinz** @everyone pinned a message to this channel.'),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pin1')),
          matching: find.byType(AccordMessageContent),
        ),
        findsNothing,
      );

      // Tapping Jump on the pin system message highlights the referenced target.
      await tester.tap(find.text('Jump'));
      await _tick(tester);

      expect(_hasRowHighlight(tester, 'm1'), isTrue);
    },
  );

  testWidgets(
    'pinned messages dialog shows formatted timestamps and invokes Jump callback',
    (tester) async {
      const iso = '2026-06-05T14:30:00Z';
      final pinned = AccordMessage(
        id: 'm1',
        channelId: _channelId,
        authorId: _authorId,
        content: 'Pinned body',
        pinned: true,
        timestamp: iso,
      );
      final harness = _Harness(history: [pinned], pins: [pinned]);
      addTearDown(() => harness.dispose(tester));

      AccordMessage? jumped;
      await tester.pumpWidget(
        harness.app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showPinnedMessages(
                context,
                channelId: _channelId,
                canManage: false,
                onJump: (m) => jumped = m,
              ),
              child: const Text('Open pins'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open pins'));
      await _tick(tester);

      expect(find.text('Pinned body'), findsOneWidget);
      expect(find.text(messageTimestampFromIso(iso)), findsOneWidget);
      expect(find.byTooltip('Jump to message'), findsOneWidget);

      await tester.tap(find.byTooltip('Jump to message'));
      await tester.pumpAndSettle();

      expect(jumped?.id, 'm1');
      expect(find.text('Pinned messages'), findsNothing);

      // Tapping the pinned row itself also closes the dialog and triggers Jump.
      jumped = null;
      await tester.tap(find.text('Open pins'));
      await _tick(tester);
      await tester.tap(find.text('Pinned body'));
      await tester.pumpAndSettle();

      expect(jumped?.id, 'm1');
      expect(find.text('Pinned messages'), findsNothing);
    },
  );

  testWidgets(
    'MessagePane pinned dialog Jump scrolls/highlights loaded message and fetches unloaded ones',
    (tester) async {
      final loadedTarget = AccordMessage(
        id: 'm1',
        channelId: _channelId,
        authorId: _authorId,
        content: 'Loaded pinned message',
        pinned: true,
        timestamp: '2026-06-05T14:00:00Z',
      );
      final olderPinned = AccordMessage(
        id: 'm0',
        channelId: _channelId,
        authorId: _authorId,
        content: 'Older unloaded pinned message',
        pinned: true,
        timestamp: '2026-06-01T09:15:00Z',
      );
      final harness = _Harness(
        history: [loadedTarget],
        pins: [loadedTarget, olderPinned],
        fetchById: {'m0': olderPinned},
      );
      addTearDown(() => harness.dispose(tester));

      await tester.pumpWidget(harness.pane());
      await _tick(tester);

      // Open pinned messages from MessagePane header.
      await tester.tap(find.byTooltip('Pinned messages'));
      await _tick(tester);

      expect(find.text('Loaded pinned message'), findsOneWidget);
      expect(find.text('Older unloaded pinned message'), findsOneWidget);
      expect(
        find.text(messageTimestampFromIso('2026-06-01T09:15:00Z')),
        findsOneWidget,
      );

      // Jump to the loaded message: dialog closes and row highlights in pane.
      await tester.tap(find.byTooltip('Jump to message').first);
      await _tick(tester);

      expect(find.text('Pinned messages'), findsNothing);
      expect(_hasRowHighlight(tester, 'm1'), isTrue);

      // Jump to the older message outside loaded history: opens thread view.
      await tester.tap(find.byTooltip('Pinned messages'));
      await _tick(tester);
      await tester.tap(find.byTooltip('Jump to message').last);
      await _tick(tester);

      expect(find.byType(AccordThreadPane), findsOneWidget);
      expect(
        find.text('Older unloaded pinned message', findRichText: true),
        findsOneWidget,
      );
    },
  );
}
