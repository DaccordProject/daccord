import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/shared/components/moderation_report_row.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _theme = BonfireThemeExtension(
  foreground: Color(0xff202020),
  background: Color(0xff101010),
  dirtyWhite: Color(0xffeeeeee),
  gray: Color(0xff888888),
  darkGray: Color(0xff444444),
  primary: Color(0xff3366ff),
  red: Color(0xffff3333),
  green: Color(0xff33ff66),
  yellow: Color(0xffffcc33),
);

Widget _host(
  AccordReport report,
  void Function(AccordReport, ModerationReportAction) onAction, {
  bool canDeleteMessage = true,
  bool canKick = true,
  bool canBan = true,
}) {
  return MaterialApp(
    theme: ThemeData(extensions: const [_theme]),
    home: Scaffold(
      body: ModerationReportRow(
        report: report,
        busy: false,
        canDeleteMessage: canDeleteMessage,
        canKick: canKick,
        canBan: canBan,
        onAction: onAction,
      ),
    ),
  );
}

void main() {
  testWidgets('shows actions derived from the typed report', (tester) async {
    final report = AccordReport.fromJson({
      'id': '1',
      'target_type': 'message',
      'target_id': '2',
      'channel_id': '3',
      'author_id': '4',
      'category': 'harassment',
      'description': 'Repeated insults',
    });
    (AccordReport, ModerationReportAction)? pressed;

    await tester.pumpWidget(
      _host(report, (value, action) => pressed = (value, action)),
    );

    expect(find.text('Harassment or bullying'), findsOneWidget);
    expect(find.text('Repeated insults'), findsOneWidget);
    expect(find.text('Delete msg'), findsOneWidget);
    expect(find.text('Kick'), findsOneWidget);
    expect(find.text('Ban'), findsOneWidget);

    await tester.tap(find.text('Delete msg'));
    expect(pressed?.$1, same(report));
    expect(pressed?.$2, ModerationReportAction.deleteMessage);
  });

  testWidgets('hides target-specific actions when attribution is absent', (
    tester,
  ) async {
    final report = AccordReport(
      id: '1',
      targetType: 'other',
      targetId: '2',
      category: 'new_server_category',
    );

    await tester.pumpWidget(_host(report, (_, _) {}));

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
    final report = AccordReport.fromJson({
      'id': '1',
      'target_type': 'message',
      'target_id': '2',
      'channel_id': '3',
      'reported_user_id': '4',
      'category': 'spam',
    });

    await tester.pumpWidget(
      _host(
        report,
        (_, _) {},
        canDeleteMessage: false,
        canKick: false,
        canBan: false,
      ),
    );

    expect(find.text('Delete msg'), findsNothing);
    expect(find.text('Kick'), findsNothing);
    expect(find.text('Ban'), findsNothing);
    expect(find.text('Dismiss'), findsOneWidget);
    expect(find.text('Resolve'), findsOneWidget);
  });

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
          theme: ThemeData(extensions: const [_theme]),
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
          theme: ThemeData(extensions: const [_theme]),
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
