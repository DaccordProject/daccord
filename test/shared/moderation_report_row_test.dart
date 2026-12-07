import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/shared/components/moderation_report_row.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object? data, [int status = 200]) => http.Response(
  jsonEncode({'data': data}),
  status,
  headers: {'content-type': 'application/json'},
);

/// Real server payload shape from `accordserver/src/routes/reports.rs`
/// (`report_to_json`). Crucially, the server does not send `author_id` or
/// `reported_user_id` unless accordserver#98 is present.
Map<String, dynamic> _serverReport({
  String id = '1',
  String? spaceId = '7',
  String reporterId = '5',
  String targetType = 'message',
  String targetId = '2',
  String? channelId = '3',
  String category = 'harassment',
  String? description = 'Repeated insults',
  String status = 'pending',
  String? reportedUserId,
}) => {
  'id': id,
  'space_id': spaceId,
  'reporter_id': reporterId,
  'target_type': targetType,
  'target_id': targetId,
  'channel_id': channelId,
  'category': category,
  'description': description,
  'status': status,
  'actioned_by': null,
  'action_taken': null,
  'created_at': '2026-10-01T12:00:00Z',
  'resolved_at': null,
  if (reportedUserId != null) 'reported_user_id': reportedUserId,
};

({ProviderContainer container, AccordClient client, List<String> log}) _setup({
  Map<String, Map<String, dynamic>> messages = const {},
  Map<String, Map<String, dynamic>> users = const {},
  bool failMessage = false,
}) {
  final log = <String>[];
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(
    token: 'test-token',
    tokenType: 'Bearer',
    baseUrl: server.baseUrl,
    gatewayUrl: server.gatewayUrl,
    cdnUrl: server.cdnUrl,
    httpClient: MockClient((request) async {
      final path = request.url.path.replaceFirst('/api/v1', '');
      log.add('${request.method} $path');
      if (request.method == 'GET' && path.startsWith('/channels/')) {
        if (failMessage) {
          return http.Response(
            jsonEncode({'code': 'NOT_FOUND', 'message': 'message not found'}),
            404,
            headers: {'content-type': 'application/json'},
          );
        }
        final msg = messages[path];
        if (msg != null) return _json(msg);
        return _json(null, 404);
      }
      if (request.method == 'GET' && path.startsWith('/users/')) {
        final userId = path.substring('/users/'.length);
        final user = users[userId];
        if (user != null) return _json(user);
        return _json(null, 404);
      }
      if (request.method == 'PATCH' &&
          (path.startsWith('/admin/reports/') ||
              path.contains('/reports/'))) {
        return _json(_serverReport(status: 'actioned'));
      }
      if (request.method == 'DELETE' && path.contains('/members/')) {
        return http.Response('', 204);
      }
      if (request.method == 'PUT' && path.contains('/bans/')) {
        return _json({'deleted_messages': 0});
      }
      if (request.method == 'DELETE' && path.contains('/messages/')) {
        return http.Response('', 204);
      }
      return _json(null, 404);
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
            userId: '1',
            username: 'admin',
            isAdmin: true,
          ),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(client.dispose);
  return (container: container, client: client, log: log);
}

Widget _host(
  ProviderContainer container,
  AccordReport report,
  ModerationReportActionCallback onAction, {
  String? spaceName,
  bool canDeleteMessage = true,
  bool canKick = true,
  bool canBan = true,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ModerationReportRow(
            report: report,
            busy: false,
            spaceName: spaceName,
            canDeleteMessage: canDeleteMessage,
            canKick: canKick,
            canBan: canBan,
            onAction: onAction,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'message report without reported_user_id fetches message, displays '
    'content/author/reporter, and falls back to author for Kick/Ban',
    (tester) async {
      final env = _setup(
        messages: {
          '/channels/3/messages/2': {
            'id': '2',
            'channel_id': '3',
            'author_id': '4',
            'content': 'You are awful',
            'timestamp': '2026-10-01T11:55:00Z',
          },
        },
        users: {
          '4': {'id': '4', 'username': 'evil', 'display_name': 'Evil User'},
          '5': {'id': '5', 'username': 'reporter', 'display_name': 'Alice'},
        },
      );
      final report = AccordReport.fromJson(_serverReport());
      expect(report.reportedUserId, isNull);

      (AccordReport, ModerationReportAction, ModerationReportResolution)?
      pressed;

      await tester.pumpWidget(
        _host(
          env.container,
          report,
          (value, action, resolved) => pressed = (value, action, resolved),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Harassment or bullying'), findsOneWidget);
      expect(find.text('Repeated insults'), findsOneWidget);
      expect(find.text('You are awful'), findsOneWidget);
      expect(find.text('Evil User (@evil)'), findsOneWidget);
      expect(find.text('Alice (@reporter)'), findsOneWidget);
      expect(find.text('Reported by'), findsOneWidget);

      expect(find.text('Delete msg'), findsOneWidget);
      expect(find.text('Kick'), findsOneWidget);
      expect(find.text('Ban'), findsOneWidget);

      await tester.tap(find.text('Kick'));
      expect(pressed?.$1, same(report));
      expect(pressed?.$2, ModerationReportAction.kick);
      expect(pressed?.$3.targetUserId, '4');
      expect(pressed?.$3.targetUserName, 'Evil User (@evil)');
      expect(pressed?.$3.message?.content, 'You are awful');
    },
  );

  testWidgets(
    'shows message unavailable and disables Delete msg when message fetch fails',
    (tester) async {
      final env = _setup(
        failMessage: true,
        users: {
          '5': {'id': '5', 'username': 'alice'},
        },
      );
      final report = AccordReport.fromJson(_serverReport());
      var tapped = false;

      await tester.pumpWidget(
        _host(env.container, report, (_, _, _) => tapped = true),
      );
      await tester.pumpAndSettle();

      expect(find.text('Message unavailable'), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);

      final deleteButton = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('Delete msg'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      expect(deleteButton.onPressed, isNull);

      await tester.tap(find.text('Delete msg'));
      expect(tapped, isFalse);

      // Without reported_user_id or a fetched message, Kick/Ban are hidden.
      expect(find.text('Kick'), findsNothing);
      expect(find.text('Ban'), findsNothing);
      expect(find.text('Dismiss'), findsOneWidget);
      expect(find.text('Resolve'), findsOneWidget);
    },
  );

  testWidgets(
    'relies on server-supplied reported_user_id even when message is unavailable',
    (tester) async {
      final env = _setup(
        failMessage: true,
        users: {
          '4': {'id': '4', 'username': 'troll'},
          '5': {'id': '5', 'username': 'alice'},
        },
      );
      final report = AccordReport.fromJson(
        _serverReport(reportedUserId: '4'),
      );

      await tester.pumpWidget(_host(env.container, report, (_, _, _) {}));
      await tester.pumpAndSettle();

      expect(find.text('Message unavailable'), findsOneWidget);
      expect(find.text('Reported user'), findsOneWidget);
      expect(find.text('troll'), findsOneWidget);
      expect(find.text('Kick'), findsOneWidget);
      expect(find.text('Ban'), findsOneWidget);
    },
  );

  testWidgets('user report resolves reported user and reporter', (tester) async {
    final env = _setup(
      users: {
        '4': {'id': '4', 'username': 'spammer', 'display_name': 'Spam Bot'},
        '5': {'id': '5', 'username': 'bob'},
      },
    );
    final report = AccordReport.fromJson(
      _serverReport(
        targetType: 'user',
        targetId: '4',
        channelId: null,
        category: 'spam',
        description: 'DM spam',
      ),
    );

    await tester.pumpWidget(_host(env.container, report, (_, _, _) {}));
    await tester.pumpAndSettle();

    expect(find.text('Reported user'), findsOneWidget);
    expect(find.text('Spam Bot (@spammer)'), findsOneWidget);
    expect(find.text('bob'), findsOneWidget);
    expect(find.text('Delete msg'), findsNothing);
    expect(find.text('Kick'), findsOneWidget);
    expect(find.text('Ban'), findsOneWidget);
  });

  testWidgets('space-less DM report shows Direct message and hides Kick/Ban', (
    tester,
  ) async {
    final env = _setup(
      messages: {
        '/channels/99/messages/2': {
          'id': '2',
          'channel_id': '99',
          'author_id': '4',
          'content': 'Unwanted DM',
          'timestamp': '2026-10-01T11:55:00Z',
        },
      },
      users: {
        '4': {'id': '4', 'username': 'stranger'},
        '5': {'id': '5', 'username': 'alice'},
      },
    );
    final report = AccordReport.fromJson(
      _serverReport(spaceId: null, channelId: '99'),
    );

    await tester.pumpWidget(_host(env.container, report, (_, _, _) {}));
    await tester.pumpAndSettle();

    expect(find.text('Direct message'), findsOneWidget);
    expect(find.text('Unwanted DM'), findsOneWidget);
    expect(find.text('stranger'), findsOneWidget);
    expect(find.text('Kick'), findsNothing);
    expect(find.text('Ban'), findsNothing);
    expect(find.text('Dismiss'), findsOneWidget);
    expect(find.text('Resolve'), findsOneWidget);
  });

  testWidgets('never displays raw ciphertext for encrypted messages', (
    tester,
  ) async {
    final env = _setup(
      messages: {
        '/channels/99/messages/2': {
          'id': '2',
          'channel_id': '99',
          'author_id': '4',
          'content': 'daccord-e2ee:v2:opaque-ciphertext-payload',
          'timestamp': '2026-10-01T11:55:00Z',
        },
      },
      users: {
        '4': {'id': '4', 'username': 'stranger'},
        '5': {'id': '5', 'username': 'alice'},
      },
    );
    final report = AccordReport.fromJson(
      _serverReport(spaceId: null, channelId: '99'),
    );

    await tester.pumpWidget(_host(env.container, report, (_, _, _) {}));
    await tester.pumpAndSettle();

    expect(find.text('Encrypted message (cannot preview)'), findsOneWidget);
    expect(find.textContaining('opaque-ciphertext-payload'), findsNothing);
  });

  testWidgets('hides target-specific actions when attribution is absent', (
    tester,
  ) async {
    final env = _setup();
    final report = AccordReport(
      id: '1',
      spaceId: '7',
      targetType: 'other',
      targetId: '2',
      category: 'new_server_category',
    );

    await tester.pumpWidget(_host(env.container, report, (_, _, _) {}));
    await tester.pumpAndSettle();

    expect(find.text('new_server_category'), findsOneWidget);
    expect(find.text('Delete msg'), findsNothing);
    expect(find.text('Kick'), findsNothing);
    expect(find.text('Ban'), findsNothing);
    expect(find.text('Dismiss'), findsOneWidget);
    expect(find.text('Resolve'), findsOneWidget);
  });

  testWidgets('gates Delete msg, Kick, and Ban on moderator permissions', (
    tester,
  ) async {
    final env = _setup(
      messages: {
        '/channels/3/messages/2': {
          'id': '2',
          'channel_id': '3',
          'author_id': '4',
          'content': 'Spam message',
          'timestamp': '2026-10-01T11:55:00Z',
        },
      },
      users: {
        '4': {'id': '4', 'username': 'spammer'},
        '5': {'id': '5', 'username': 'alice'},
      },
    );
    final report = AccordReport.fromJson(
      _serverReport(reportedUserId: '4', category: 'spam'),
    );

    await tester.pumpWidget(
      _host(
        env.container,
        report,
        (_, _, _) {},
        canDeleteMessage: false,
        canKick: false,
        canBan: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Delete msg'), findsNothing);
    expect(find.text('Kick'), findsNothing);
    expect(find.text('Ban'), findsNothing);
    expect(find.text('Dismiss'), findsOneWidget);
    expect(find.text('Resolve'), findsOneWidget);
  });

  testWidgets(
    'Kick and Ban confirmations display target name and use fallback authorId',
    (tester) async {
      final env = _setup(
        messages: {
          '/channels/3/messages/2': {
            'id': '2',
            'channel_id': '3',
            'author_id': '4',
            'content': 'Bad stuff',
            'timestamp': '2026-10-01T11:55:00Z',
          },
        },
        users: {
          '4': {'id': '4', 'username': 'evil', 'display_name': 'Evil User'},
          '5': {'id': '5', 'username': 'alice'},
        },
      );
      final report = AccordReport.fromJson(_serverReport());
      var resolvedCount = 0;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: env.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => ModerationReportRow(
                  report: report,
                  busy: false,
                  onAction: (r, action, resolved) {
                    runModerationReportAction(
                      context,
                      env.client,
                      spaceId: r.spaceId,
                      report: r,
                      action: action,
                      targetUserId: resolved.targetUserId,
                      targetUserName: resolved.targetUserName,
                      onBusy: (_) {},
                      onError: (_) {},
                      onResolved: (_, _) => resolvedCount++,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Kick shows target's name in confirmation dialog.
      await tester.tap(find.text('Kick'));
      await tester.pumpAndSettle();
      expect(
        find.text('Kick Evil User (@evil) and action this report?'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Kick'));
      await tester.pumpAndSettle();
      expect(env.log, contains('DELETE /spaces/7/members/4'));
      expect(env.log, contains('PATCH /spaces/7/reports/1'));
      expect(resolvedCount, 1);

      // Ban shows target's name in ban dialog.
      await tester.tap(find.text('Ban'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Evil User (@evil) will be banned from the space and removed.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Ban'));
      await tester.pumpAndSettle();
      expect(env.log, contains('PUT /spaces/7/bans/4'));
      expect(resolvedCount, 2);
    },
  );

  testWidgets(
    'runModerationReportAction routes space-less report resolve to /admin/reports/{id}',
    (tester) async {
      final env = _setup(failMessage: true);
      final report = AccordReport.fromJson(
        _serverReport(id: '42', spaceId: null, channelId: '99'),
      );
      var resolved = false;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: env.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => ModerationReportRow(
                  report: report,
                  busy: false,
                  onAction: (r, action, _) {
                    runModerationReportAction(
                      context,
                      env.client,
                      spaceId: r.spaceId,
                      report: r,
                      action: action,
                      onBusy: (_) {},
                      onError: (_) {},
                      onResolved: (_, _) => resolved = true,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Dismiss'));
      await tester.pumpAndSettle();

      expect(resolved, isTrue);
      expect(env.log, contains('PATCH /admin/reports/42'));
      expect(env.log.any((r) => r.contains('/spaces/')), isFalse);
    },
  );

  testWidgets(
    'runModerationReportAction sends actioned on resolve and dismissed on dismiss',
    (tester) async {
      final sentBodies = <Map<String, dynamic>>[];
      final client = AccordClient(
        token: 't',
        baseUrl: 'https://accord.example.test',
        httpClient: MockClient((request) async {
          sentBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'data': {'id': 'r1', 'status': 'actioned'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);

      final report = AccordReport(
        id: 'r1',
        spaceId: 's1',
        targetType: 'user',
        targetId: 'u2',
        category: 'spam',
        status: 'pending',
      );
      final resolved = <(String, String?)>[];
      late BuildContext captured;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      await runModerationReportAction(
        captured,
        client,
        spaceId: 's1',
        report: report,
        action: ModerationReportAction.resolve,
        onBusy: (_) {},
        onError: (e) => fail('unexpected error: $e'),
        onResolved: (status, actionTaken) =>
            resolved.add((status, actionTaken)),
      );

      await runModerationReportAction(
        captured,
        client,
        spaceId: 's1',
        report: report,
        action: ModerationReportAction.dismiss,
        onBusy: (_) {},
        onError: (e) => fail('unexpected error: $e'),
        onResolved: (status, actionTaken) =>
            resolved.add((status, actionTaken)),
      );

      expect(sentBodies, [
        {'status': 'actioned', 'action_taken': 'none'},
        {'status': 'dismissed'},
      ]);
      expect(resolved, [('actioned', 'none'), ('dismissed', null)]);
    },
  );

  testWidgets(
    'banning from a report sends reason and shows deleted message count snackbar',
    (tester) async {
      Map<String, dynamic>? banBody;
      final client = AccordClient(
        token: 't',
        baseUrl: 'https://accord.example.test',
        httpClient: MockClient((request) async {
          if (request.method == 'PUT' && request.url.path.contains('/bans/')) {
            banBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'data': {'deleted_message_count': 3},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'data': {'id': 'r1', 'status': 'actioned'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);

      final report = AccordReport(
        id: 'r1',
        spaceId: 's1',
        targetType: 'user',
        targetId: 'u2',
        category: 'spam',
        status: 'pending',
      );
      String? resolvedStatus;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => runModerationReportAction(
                  context,
                  client,
                  spaceId: 's1',
                  report: report,
                  action: ModerationReportAction.ban,
                  onBusy: (_) {},
                  onError: (e) => fail('unexpected error: $e'),
                  onResolved: (status, _) => resolvedStatus = status,
                ),
                child: const Text('Run ban'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Run ban'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Spamming links');
      await tester.tap(find.text("Don't delete any"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Previous hour').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Ban'));
      await tester.pumpAndSettle();

      expect(banBody, {
        'delete_message_seconds': 3600,
        'reason': 'Spamming links',
      });
      expect(resolvedStatus, 'actioned');
      expect(
        find.text('Banned The reported member and deleted 3 messages'),
        findsOneWidget,
      );
    },
  );
}
