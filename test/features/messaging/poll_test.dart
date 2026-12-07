import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/controllers/hidden_messages.dart';
import 'package:bonfire/features/messaging/utils/poll_display.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/messaging/views/poll_view.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channelId = 'c1';
const _spaceId = 's1';
const _selfId = 'u1';
const _themId = 'u2';

class _FakeSettingsController extends SettingsController {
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

Map<String, dynamic> _pollJson({
  String question = 'Pizza or sushi?',
  bool? meFirst,
  bool? meSecond,
  bool closed = false,
  bool multi = false,
  String? expires,
  int firstVotes = 3,
  int secondVotes = 1,
  String firstText = 'Pizza',
  String secondText = 'Sushi',
}) => {
  'question': question,
  'answers': [
    {
      'answer_id': 1,
      'text': firstText,
      'votes': firstVotes,
      if (meFirst != null) 'me': meFirst,
    },
    {
      'answer_id': 2,
      'text': secondText,
      'emoji': '🍣',
      'votes': secondVotes,
      if (meSecond != null) 'me': meSecond,
    },
  ],
  'allow_multiselect': multi,
  'expires_at':
      expires ??
      DateTime.now().toUtc().add(const Duration(hours: 3)).toIso8601String(),
  'closed': closed,
  'total_votes': firstVotes + secondVotes,
};

Map<String, dynamic> _msgJson(
  String id, {
  String authorId = _selfId,
  String content = '',
  Map<String, dynamic>? poll,
}) => {
  'id': id,
  'channel_id': _channelId,
  'space_id': _spaceId,
  'author_id': authorId,
  'content': content,
  'timestamp': '2026-10-22T12:00:00Z',
  if (poll != null) 'poll': poll,
};

Widget _host(Widget child) => MaterialApp(
  theme: buildAppTheme(AppThemePreset.dark),
  home: Scaffold(body: child),
);

Future<void> _tick(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _PaneHarness {
  _PaneHarness({
    required List<Map<String, dynamic>> initialMessages,
    this.spaceId = _spaceId,
    this.canManageMessagesOverride = false,
    Future<http.Response> Function(http.Request request)? onPollRequest,
  }) {
    final responder = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'GET' &&
          request.url.path.endsWith('/channels/$_channelId/messages')) {
        return http.Response(
          jsonEncode(initialMessages),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.contains('/polls') && onPollRequest != null) {
        return onPollRequest(request);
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
        settingsControllerProvider.overrideWith(_FakeSettingsController.new),
        hiddenMessagesControllerProvider.overrideWith(_FakeHiddenMessages.new),
        blockedUsersControllerProvider('').overrideWith(_FakeBlockedUsers.new),
      ],
    );
  }

  final List<String> requests = [];
  final String? spaceId;
  final bool? canManageMessagesOverride;
  late final AccordClient client;
  late final ProviderContainer container;

  Widget get app => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(
        body: MessagePane(
          channel: null,
          channelId: _channelId,
          spaceId: spaceId,
          canManageMessagesOverride: canManageMessagesOverride,
        ),
      ),
    ),
  );

  void dispose() => client.dispose();
}

void main() {
  group('poll display helpers', () {
    test('durations read naturally', () {
      expect(pollDurationLabel(1), '1 hour');
      expect(pollDurationLabel(8), '8 hours');
      expect(pollDurationLabel(24), '1 day');
      expect(pollDurationLabel(72), '3 days');
      expect(pollDurationLabel(168), '1 week');
      expect(pollDurationLabel(336), '2 weeks');
    });

    test('percentages round, clamp, and survive zero votes', () {
      expect(pollPercent(1, 3), 33);
      expect(pollPercent(2, 3), 67);
      expect(pollPercent(0, 0), 0);
      expect(pollPercent(-1, 5), 0);
      expect(pollPercent(5, 3), 100);
    });

    test('footer shows votes and time left, or closed', () {
      final now = DateTime.utc(2026, 10, 22, 12);
      expect(
        pollFooter(
          totalVotes: 1,
          closed: false,
          expiresAt: now.add(const Duration(hours: 5)),
          now: now,
        ),
        '1 vote · ends in 5h',
      );
      expect(
        pollFooter(
          totalVotes: 4,
          closed: false,
          expiresAt: now.add(const Duration(days: 2, hours: 1)),
          now: now,
        ),
        '4 votes · ends in 2d',
      );
      expect(
        pollFooter(
          totalVotes: 4,
          closed: false,
          expiresAt: now.subtract(const Duration(minutes: 1)),
          now: now,
        ),
        '4 votes · Poll closed',
      );
      expect(
        pollFooter(totalVotes: 0, closed: true, expiresAt: null, now: now),
        '0 votes · Poll closed',
      );
    });

    test('blank answers are dropped', () {
      expect(filledPollAnswers([' a ', '', '  ', 'b']), ['a', 'b']);
    });
  });

  group('keepViewerState', () {
    test('keeps known reactions and viewer poll picks on broadcast update', () {
      final previous = AccordMessage.fromJson({
        'id': '1',
        'channel_id': 'c',
        'author_id': 'u',
        'content': '',
        'reactions': [
          {
            'emoji': {'name': '👍'},
            'count': 2,
            'me': true,
          },
        ],
        'poll': _pollJson(meFirst: true, meSecond: false),
      });
      final broadcast = AccordMessage.fromJson({
        'id': '1',
        'channel_id': 'c',
        'author_id': 'u',
        'content': '',
        'poll': _pollJson(firstVotes: 5, secondVotes: 2),
      });
      keepViewerState(broadcast, previous);
      expect(broadcast.reactions, hasLength(1));
      expect(broadcast.poll!.answers.first.me, isTrue);
      expect(broadcast.poll!.answers.last.me, isFalse);
      expect(broadcast.poll!.answers.first.votes, 5);
    });

    test('handles messages without polls backward-compatibly', () {
      final previous = AccordMessage.fromJson({
        'id': '1',
        'channel_id': 'c',
        'author_id': 'u',
        'content': 'hello',
      });
      final next = AccordMessage.fromJson({
        'id': '1',
        'channel_id': 'c',
        'author_id': 'u',
        'content': 'hello edited',
      });
      keepViewerState(next, previous);
      expect(next.poll, isNull);
      expect(next.content, 'hello edited');
    });
  });

  group('PollView', () {
    testWidgets('voting calls back, and a picked answer withdraws', (
      tester,
    ) async {
      final calls = <String>[];
      await tester.pumpWidget(
        _host(
          PollView(
            poll: AccordPoll.fromJson(
              _pollJson(meFirst: true, meSecond: false),
            ),
            onVote: (answerId, {required remove}) async {
              calls.add('$answerId:$remove');
              return null;
            },
          ),
        ),
      );
      expect(find.text('Pizza or sushi?'), findsOneWidget);
      expect(find.text('75% (3)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('poll-answer-2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('poll-answer-1')));
      await tester.pump();
      expect(calls, ['2:false', '1:true']);
    });

    testWidgets('results stay hidden before voting and multi-select shows checkboxes', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          PollView(
            poll: AccordPoll.fromJson(
              _pollJson(meFirst: false, meSecond: false, multi: true),
            ),
            onVote: (answerId, {required remove}) async => null,
          ),
        ),
      );
      expect(find.text('75% (3)'), findsNothing);
      expect(find.text('Select one or more answers'), findsOneWidget);
      expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(2));
    });

    testWidgets('a closed poll shows results and ignores taps', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _host(
          PollView(
            poll: AccordPoll.fromJson(_pollJson(closed: true)),
            onVote: (answerId, {required remove}) async {
              tapped = true;
              return null;
            },
          ),
        ),
      );
      expect(find.text('75% (3)'), findsOneWidget);
      expect(find.textContaining('Poll closed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('poll-answer-1')));
      await tester.pump();
      expect(tapped, isFalse);
    });

    testWidgets('a failed vote shows the reason', (tester) async {
      await tester.pumpWidget(
        _host(
          PollView(
            poll: AccordPoll.fromJson(
              _pollJson(meFirst: false, meSecond: false),
            ),
            onVote: (answerId, {required remove}) async =>
                'this poll has ended',
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('poll-answer-1')));
      await tester.pump();
      expect(find.text('this poll has ended'), findsOneWidget);
    });

    testWidgets('adapts cleanly to narrow mobile screen without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _host(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48),
            child: PollView(
              poll: AccordPoll.fromJson(
                _pollJson(
                  question: 'Which long community event time works best?',
                  meFirst: true,
                  meSecond: false,
                  firstText:
                      'Saturday afternoon with extended Q&A and live demos',
                  secondText: 'Sunday evening with lightning talks',
                  firstVotes: 1234,
                  secondVotes: 567,
                ),
              ),
              onVote: (answerId, {required remove}) async => null,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('69% (1234)'), findsOneWidget);
      expect(find.text('31% (567)'), findsOneWidget);
    });
  });

  group('showCreatePollDialog', () {
    testWidgets('desktop opens AlertDialog, validates, and submits poll', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? submitted;
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCreatePollDialog(
                context,
                create: ({
                  required question,
                  required answers,
                  required allowMultiselect,
                  required durationHours,
                }) async {
                  submitted = {
                    'question': question,
                    'answers': answers,
                    'allowMultiselect': allowMultiselect,
                    'durationHours': durationHours,
                  };
                  return null;
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byKey(const Key('poll-create-sheet')), findsNothing);

      // Post is disabled until question and at least one answer are filled.
      expect(
        tester.widget<FilledButton>(find.byKey(const Key('poll-post'))).onPressed,
        isNull,
      );

      await tester.enterText(
        find.byKey(const Key('poll-question')),
        '  Favorite snack?  ',
      );
      await tester.enterText(
        find.byKey(const Key('poll-answer-field-0')),
        '  Chips ',
      );
      await tester.tap(find.byKey(const Key('poll-add-answer')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('poll-answer-field-2')),
        'Popcorn',
      );
      await tester.ensureVisible(find.byKey(const Key('poll-multiselect')));
      await tester.tap(find.byKey(const Key('poll-multiselect')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('poll-post')));
      await tester.pumpAndSettle();

      expect(submitted, {
        'question': 'Favorite snack?',
        'answers': ['Chips', 'Popcorn'],
        'allowMultiselect': true,
        'durationHours': 24,
      });
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('narrow mobile screen opens bottom sheet and submits cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? createdQuestion;
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCreatePollDialog(
                context,
                create: ({
                  required question,
                  required answers,
                  required allowMultiselect,
                  required durationHours,
                }) async {
                  createdQuestion = question;
                  return null;
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('poll-create-sheet')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.enterText(
        find.byKey(const Key('poll-question')),
        'Mobile poll?',
      );
      await tester.enterText(
        find.byKey(const Key('poll-answer-field-0')),
        'Yes',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('poll-post')));
      await tester.pumpAndSettle();

      expect(createdQuestion, 'Mobile poll?');
      expect(find.byKey(const Key('poll-create-sheet')), findsNothing);
    });
  });

  group('MessagePane polls integration', () {
    testWidgets('composer hides poll button in DMs', (tester) async {
      final dm = _PaneHarness(initialMessages: const [], spaceId: null);
      addTearDown(dm.dispose);
      await tester.pumpWidget(dm.app);
      await _tick(tester);
      expect(find.byKey(const Key('poll-create')), findsNothing);
    });

    testWidgets('composer shows poll button in space channels', (tester) async {
      final space = _PaneHarness(initialMessages: const [], spaceId: _spaceId);
      addTearDown(space.dispose);
      await tester.pumpWidget(space.app);
      await _tick(tester);
      expect(find.byKey(const Key('poll-create')), findsOneWidget);
    });

    testWidgets('creates a poll, votes, receives live update, and ends early', (
      tester,
    ) async {
      final harness = _PaneHarness(
        initialMessages: [
          _msgJson('m0', authorId: _themId, content: 'Regular message'),
        ],
        onPollRequest: (request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/channels/$_channelId/polls')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'data': _msgJson(
                  'm1',
                  authorId: _selfId,
                  poll: _pollJson(
                    question: body['question'] as String,
                    meFirst: false,
                    meSecond: false,
                    firstVotes: 0,
                    secondVotes: 0,
                  ),
                ),
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'PUT' &&
              request.url.path.endsWith(
                '/channels/$_channelId/polls/m1/answers/1/@me',
              )) {
            return http.Response(
              jsonEncode({
                'data': _msgJson(
                  'm1',
                  authorId: _selfId,
                  poll: _pollJson(
                    question: 'Lunch?',
                    meFirst: true,
                    meSecond: false,
                    firstVotes: 1,
                    secondVotes: 0,
                  ),
                ),
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/channels/$_channelId/polls/m1/expire')) {
            return http.Response(
              jsonEncode({
                'data': _msgJson(
                  'm1',
                  authorId: _selfId,
                  poll: _pollJson(
                    question: 'Lunch?',
                    meFirst: true,
                    meSecond: false,
                    firstVotes: 3,
                    secondVotes: 1,
                    closed: true,
                  ),
                ),
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{"error":{"message":"unexpected"}}', 400);
        },
      );
      addTearDown(harness.dispose);

      await tester.pumpWidget(harness.app);
      await _tick(tester);

      // Backward compatibility: regular message without a poll renders normally.
      expect(find.text('Regular message', findRichText: true), findsOneWidget);

      // Create poll via composer button.
      await tester.tap(find.byKey(const Key('poll-create')));
      await _tick(tester);
      await tester.enterText(find.byKey(const Key('poll-question')), 'Lunch?');
      await tester.enterText(
        find.byKey(const Key('poll-answer-field-0')),
        'Pizza',
      );
      await tester.enterText(
        find.byKey(const Key('poll-answer-field-1')),
        'Sushi',
      );
      await tester.tap(find.byKey(const Key('poll-post')));
      await _tick(tester);

      expect(find.text('Lunch?'), findsOneWidget);
      expect(find.text('100% (1)'), findsNothing);

      // Vote for answer 1.
      await tester.tap(find.byKey(const ValueKey('poll-answer-1')));
      await _tick(tester);
      expect(find.text('100% (1)'), findsOneWidget);

      // Live message.update broadcast (counts only, no `me` flags) updates percentages
      // while preserving our own vote selection.
      final broadcast = AccordMessage.fromJson(
        _msgJson(
          'm1',
          authorId: _selfId,
          poll: _pollJson(
            question: 'Lunch?',
            firstVotes: 3,
            secondVotes: 1,
          ),
        ),
      );
      harness.container
          .read(accordMessagesControllerProvider('', _channelId).notifier)
          .updateMessage(broadcast);
      await _tick(tester);
      expect(find.text('75% (3)'), findsOneWidget);
      expect(find.text('25% (1)'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);

      // Author ends poll early via message actions menu.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('m1')),
          matching: find.byTooltip('Message actions'),
        ),
      );
      await _tick(tester);
      expect(
        find.widgetWithText(PopupMenuItem<String>, 'End poll'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'End poll'));
      await _tick(tester);

      expect(find.textContaining('Poll closed'), findsOneWidget);
    });

    testWidgets('non-author without manage_messages does not see End poll', (
      tester,
    ) async {
      final nonMod = _PaneHarness(
        initialMessages: [
          _msgJson(
            'm2',
            authorId: _themId,
            poll: _pollJson(meFirst: false, meSecond: false),
          ),
        ],
        canManageMessagesOverride: false,
      );
      addTearDown(nonMod.dispose);
      await tester.pumpWidget(nonMod.app);
      await _tick(tester);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('m2')),
          matching: find.byTooltip('Message actions'),
        ),
      );
      await _tick(tester);
      expect(
        find.widgetWithText(PopupMenuItem<String>, 'End poll'),
        findsNothing,
      );
    });

    testWidgets('moderator sees End poll action on another user\'s poll', (
      tester,
    ) async {
      final mod = _PaneHarness(
        initialMessages: [
          _msgJson(
            'm2',
            authorId: _themId,
            poll: _pollJson(meFirst: false, meSecond: false),
          ),
        ],
        canManageMessagesOverride: true,
      );
      addTearDown(mod.dispose);
      await tester.pumpWidget(mod.app);
      await _tick(tester);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('m2')),
          matching: find.byTooltip('Message actions'),
        ),
      );
      await _tick(tester);
      expect(
        find.widgetWithText(PopupMenuItem<String>, 'End poll'),
        findsOneWidget,
      );
    });
  });
}
