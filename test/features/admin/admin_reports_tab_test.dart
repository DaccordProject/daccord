import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/admin/views/admin_reports_tab.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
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

Map<String, dynamic> _reportJson({
  required String id,
  String? spaceId,
  String reporterId = 'u2',
  String targetType = 'message',
  String targetId = 'm1',
  String? channelId = 'c1',
  String category = 'harassment',
  String? description,
  String status = 'pending',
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
};

({ProviderContainer container, List<String> log}) _setup(
  Future<http.Response> Function(http.Request request, String path) handler,
) {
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
      final query = request.url.query.isEmpty ? '' : '?${request.url.query}';
      log.add('${request.method} $path$query');
      return handler(request, path);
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
            username: 'admin',
            isAdmin: true,
          ),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(client.dispose);
  return (container: container, log: log);
}

Widget _app(ProviderContainer container) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    theme: buildAppTheme(AppThemePreset.dark),
    home: const Scaffold(body: AdminReportsTab()),
  ),
);

void main() {
  testWidgets(
    'loads from /admin/reports including DM reports and resolves via /admin/reports/{id}',
    (tester) async {
      final env = _setup((request, path) async {
        if (request.method == 'GET' && path == '/admin/reports') {
          return _json([
            _reportJson(
              id: 'r_dm',
              spaceId: null,
              channelId: 'dm1',
              targetId: 'm_dm',
              description: 'Harassing DM',
            ),
            _reportJson(
              id: 'r_unjoined',
              spaceId: 's_unjoined',
              channelId: 'c_unjoined',
              targetId: 'm_space',
              category: 'spam',
              description: 'Spam in unjoined space',
            ),
          ]);
        }
        if (request.method == 'GET' && path == '/channels/dm1/messages/m_dm') {
          return _json({
            'id': 'm_dm',
            'channel_id': 'dm1',
            'author_id': 'u3',
            'content': 'Leave me alone? No!',
            'timestamp': '2026-10-01T11:59:00Z',
          });
        }
        if (request.method == 'GET' &&
            path == '/channels/c_unjoined/messages/m_space') {
          return _json({
            'id': 'm_space',
            'channel_id': 'c_unjoined',
            'author_id': 'u4',
            'content': 'Buy cheap coins now',
            'timestamp': '2026-10-01T11:58:00Z',
          });
        }
        if (request.method == 'GET' && path == '/users/u2') {
          return _json({'id': 'u2', 'username': 'reporter'});
        }
        if (request.method == 'GET' && path == '/users/u3') {
          return _json({'id': 'u3', 'username': 'dm_sender'});
        }
        if (request.method == 'GET' && path == '/users/u4') {
          return _json({'id': 'u4', 'username': 'spammer'});
        }
        if (request.method == 'PATCH' && path == '/admin/reports/r_dm') {
          return _json(_reportJson(id: 'r_dm', status: 'dismissed'));
        }
        return _json(null, 404);
      });

      await tester.pumpWidget(_app(env.container));
      await tester.pumpAndSettle();

      // Queried /admin/reports directly — never fanned out to /spaces/*/reports.
      expect(
        env.log,
        contains('GET /admin/reports?status=pending&limit=25'),
      );
      expect(
        env.log.any((r) => r.contains('/spaces/') && r.contains('/reports')),
        isFalse,
      );

      // Both reports are shown: DM report has "Direct message" label and
      // unjoined space report is also visible.
      expect(find.text('Direct message'), findsOneWidget);
      expect(find.text('Harassing DM'), findsOneWidget);
      expect(find.text('Leave me alone? No!'), findsOneWidget);
      expect(find.text('Spam in unjoined space'), findsOneWidget);
      expect(find.text('Buy cheap coins now'), findsOneWidget);

      // Dismissing the DM report routes to PATCH /admin/reports/r_dm.
      await tester.tap(find.text('Dismiss').first);
      await tester.pumpAndSettle();

      expect(env.log, contains('PATCH /admin/reports/r_dm'));
      expect(find.text('Harassing DM'), findsNothing);
      expect(find.text('Spam in unjoined space'), findsOneWidget);
    },
  );

  testWidgets('paginates /admin/reports using before cursor', (tester) async {
    final firstPage = [
      for (var i = 25; i >= 1; i--)
        _reportJson(
          id: 'r_$i',
          spaceId: 's1',
          targetType: 'user',
          targetId: 'u3',
          channelId: null,
          description: 'Report $i',
        ),
    ];
    final secondPage = [
      _reportJson(
        id: 'r_0',
        spaceId: null,
        targetType: 'user',
        targetId: 'u3',
        channelId: null,
        description: 'Oldest DM report',
      ),
    ];

    final env = _setup((request, path) async {
      if (request.method == 'GET' && path == '/admin/reports') {
        final before = request.url.queryParameters['before'];
        if (before == null) return _json(firstPage);
        if (before == 'r_1') return _json(secondPage);
        return _json([]);
      }
      if (request.method == 'GET' && path == '/users/u2') {
        return _json({'id': 'u2', 'username': 'alice'});
      }
      if (request.method == 'GET' && path == '/users/u3') {
        return _json({'id': 'u3', 'username': 'bob'});
      }
      return _json(null, 404);
    });

    await tester.pumpWidget(_app(env.container));
    await tester.pumpAndSettle();

    expect(
      env.log,
      contains('GET /admin/reports?status=pending&limit=25'),
    );

    // Scroll to the Load more footer and tap it.
    await tester.scrollUntilVisible(
      find.text('Load more'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();

    expect(
      env.log,
      contains('GET /admin/reports?status=pending&limit=25&before=r_1'),
    );
    await tester.scrollUntilVisible(
      find.text('Oldest DM report'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Oldest DM report'), findsOneWidget);
    expect(find.text('Direct message'), findsOneWidget);
  });

  testWidgets('surfaces /admin/reports load errors', (tester) async {
    final env = _setup((request, path) async {
      if (request.method == 'GET' && path == '/admin/reports') {
        return http.Response(
          jsonEncode({'code': 'FORBIDDEN', 'message': 'admin only'}),
          403,
          headers: {'content-type': 'application/json'},
        );
      }
      return _json(null, 404);
    });

    await tester.pumpWidget(_app(env.container));
    await tester.pumpAndSettle();

    expect(find.textContaining('admin only'), findsOneWidget);
  });

  testWidgets(
    'under All filter, resolving updates status in place with actioned payload',
    (tester) async {
      Map<String, dynamic>? patchBody;
      final env = _setup((request, path) async {
        if (request.method == 'GET' && path == '/admin/reports') {
          return _json([
            _reportJson(
              id: 'r_all',
              spaceId: null,
              targetType: 'user',
              targetId: 'u3',
              channelId: null,
              description: 'Keep visible under All',
            ),
          ]);
        }
        if (request.method == 'PATCH' && path == '/admin/reports/r_all') {
          patchBody = jsonDecode(request.body) as Map<String, dynamic>;
          return _json(_reportJson(id: 'r_all', status: 'actioned'));
        }
        if (request.method == 'GET' && path == '/users/u2') {
          return _json({'id': 'u2', 'username': 'alice'});
        }
        if (request.method == 'GET' && path == '/users/u3') {
          return _json({'id': 'u3', 'username': 'bob'});
        }
        return _json(null, 404);
      });

      await tester.pumpWidget(_app(env.container));
      await tester.pumpAndSettle();

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('Keep visible under All'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Resolve'));
      await tester.pumpAndSettle();

      expect(patchBody, {'status': 'actioned', 'action_taken': 'none'});
      expect(find.text('Keep visible under All'), findsOneWidget);
      expect(find.text('· Actioned'), findsOneWidget);
    },
  );
}
