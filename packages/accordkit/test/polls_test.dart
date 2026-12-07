import 'package:accordkit/accordkit.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/test_helpers.dart';

Map<String, dynamic> _pollJson({
  bool? meFirst,
  bool? meSecond,
  bool closed = false,
  bool multi = false,
  String? expiresAt = '2026-10-23T12:00:00+00:00',
  int firstVotes = 3,
  int secondVotes = 1,
}) => {
  'question': 'Pizza or sushi?',
  'answers': [
    {
      'answer_id': 1,
      'text': 'Pizza',
      'votes': firstVotes,
      if (meFirst != null) 'me': meFirst,
    },
    {
      'answer_id': 2,
      'text': 'Sushi',
      'emoji': '🍣',
      'votes': secondVotes,
      if (meSecond != null) 'me': meSecond,
    },
  ],
  'allow_multiselect': multi,
  if (expiresAt != null) 'expires_at': expiresAt,
  'closed': closed,
  'total_votes': firstVotes + secondVotes,
};

Map<String, dynamic> _pollMessageJson({
  String id = 'm1',
  String channelId = 'c1',
  Map<String, dynamic>? poll,
}) => {
  'id': id,
  'channel_id': channelId,
  'author_id': 'u1',
  'content': '',
  'timestamp': '2026-10-22T12:00:00Z',
  if (poll != null) 'poll': poll,
};

void main() {
  group('AccordPoll model', () {
    test('parses and serializes answers, emoji, and viewer votes', () {
      final poll = AccordPoll.fromJson(
        _pollJson(meFirst: true, meSecond: false, multi: true),
      );
      expect(poll.question, 'Pizza or sushi?');
      expect(poll.allowMultiselect, isTrue);
      expect(poll.closed, isFalse);
      expect(poll.totalVotes, 4);
      expect(poll.answers, hasLength(2));
      expect(poll.answers[0].answerId, 1);
      expect(poll.answers[0].text, 'Pizza');
      expect(poll.answers[0].emoji, isNull);
      expect(poll.answers[0].votes, 3);
      expect(poll.answers[0].me, isTrue);
      expect(poll.answers[1].emoji, '🍣');
      expect(poll.answers[1].me, isFalse);
      expect(poll.knowsMine, isTrue);
      expect(poll.hasMyVote, isTrue);

      final json = poll.toJson();
      final roundTrip = AccordPoll.fromJson(json);
      expect(roundTrip.question, poll.question);
      expect(roundTrip.allowMultiselect, isTrue);
      expect(roundTrip.answers[0].me, isTrue);
      expect(roundTrip.answers[1].emoji, '🍣');
      expect(roundTrip.totalVotes, 4);
    });

    test('adoptMineFrom preserves viewer picks on counts-only broadcasts', () {
      final previous = AccordPoll.fromJson(
        _pollJson(meFirst: true, meSecond: false),
      );
      final broadcast = AccordPoll.fromJson(
        _pollJson(firstVotes: 4, secondVotes: 2),
      );
      expect(broadcast.knowsMine, isFalse);
      expect(broadcast.hasMyVote, isFalse);

      broadcast.adoptMineFrom(previous);
      expect(broadcast.knowsMine, isTrue);
      expect(broadcast.answers[0].me, isTrue);
      expect(broadcast.answers[1].me, isFalse);
      expect(broadcast.answers[0].votes, 4);
      expect(broadcast.totalVotes, 6);
    });

    test('adoptMineFrom does not overwrite explicit me=false after unvote', () {
      final previous = AccordPoll.fromJson(
        _pollJson(meFirst: true, meSecond: false),
      );
      final afterUnvote = AccordPoll.fromJson(
        _pollJson(meFirst: false, meSecond: false, firstVotes: 2),
      );
      expect(afterUnvote.knowsMine, isTrue);
      expect(afterUnvote.hasMyVote, isFalse);

      afterUnvote.adoptMineFrom(previous);
      expect(afterUnvote.answers[0].me, isFalse);
      expect(afterUnvote.hasMyVote, isFalse);
    });

    test('expiresAtUtc and isClosedAt handle zone-qualified and bare UTC', () {
      final now = DateTime.utc(2026, 10, 22, 12, 0, 0);

      final open = AccordPoll.fromJson(
        _pollJson(expiresAt: '2026-10-22T15:00:00+00:00'),
      );
      expect(open.expiresAtUtc, DateTime.utc(2026, 10, 22, 15, 0, 0));
      expect(open.isClosedAt(now), isFalse);

      final barePast = AccordPoll.fromJson(
        _pollJson(expiresAt: '2026-10-22 11:59:00'),
      );
      expect(barePast.expiresAtUtc, DateTime.utc(2026, 10, 22, 11, 59, 0));
      expect(barePast.isClosedAt(now), isTrue);

      final explicitClosed = AccordPoll.fromJson(
        _pollJson(closed: true, expiresAt: '2026-10-25T12:00:00Z'),
      );
      expect(explicitClosed.isClosedAt(now), isTrue);
    });

    test('AccordMessage handles polls and remains backward-compatible', () {
      final withPoll = AccordMessage.fromJson(
        _pollMessageJson(poll: _pollJson(meFirst: true, meSecond: false)),
      );
      expect(withPoll.poll, isNotNull);
      expect(withPoll.poll!.question, 'Pizza or sushi?');
      expect(withPoll.toJson()['poll'], isA<Map<String, dynamic>>());

      final plain = AccordMessage.fromJson(_pollMessageJson());
      expect(plain.poll, isNull);
      expect(plain.toJson().containsKey('poll'), isFalse);
    });
  });

  group('PollsApi', () {
    late List<CapturedRequest> log;

    setUp(() {
      log = <CapturedRequest>[];
    });

    test('AccordClient wires polls API', () {
      final client = AccordClient(baseUrl: 'https://srv');
      addTearDown(client.dispose);
      expect(client.polls, isA<PollsApi>());
    });

    test('create posts poll payload and deserializes AccordMessage', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData(
          _pollMessageJson(
            poll: _pollJson(meFirst: false, meSecond: false, firstVotes: 0, secondVotes: 0),
          ),
        ),
      );
      final body = {
        'question': 'Pizza or sushi?',
        'answers': [
          {'text': 'Pizza'},
          {'text': 'Sushi', 'emoji': '🍣'},
        ],
        'allow_multiselect': false,
        'duration_hours': 24,
      };
      final result = await PollsApi(rest).create('c1', body);

      expect(result.ok, isTrue);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/v1/channels/c1/polls');
      expect(log.single.jsonBody, body);
      final message = result.data as AccordMessage;
      expect(message.id, 'm1');
      expect(message.poll?.question, 'Pizza or sushi?');
    });

    test('create does not retry on 429 rate limit', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => http.Response(
          '{"error":{"code":"rate_limited","message":"Slowmode","retry_after":5}}',
          429,
          headers: {'content-type': 'application/json', 'retry-after': '5'},
        ),
      );
      final result = await PollsApi(rest).create('c1', {
        'question': 'Q?',
        'answers': [
          {'text': 'A'},
        ],
      });

      expect(result.ok, isFalse);
      expect(result.statusCode, 429);
      expect(log, hasLength(1));
    });

    test('vote PUTs answer/@me and deserializes updated message', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData(
          _pollMessageJson(poll: _pollJson(meFirst: true, meSecond: false)),
        ),
      );
      final result = await PollsApi(rest).vote('c1', 'm1', 1);

      expect(result.ok, isTrue);
      expect(log.single.method, 'PUT');
      expect(log.single.url.path, '/api/v1/channels/c1/polls/m1/answers/1/@me');
      final message = result.data as AccordMessage;
      expect(message.poll?.answers.first.me, isTrue);
    });

    test('unvote DELETEs answer/@me and deserializes updated message', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData(
          _pollMessageJson(
            poll: _pollJson(meFirst: false, meSecond: false, firstVotes: 2),
          ),
        ),
      );
      final result = await PollsApi(rest).unvote('c1', 'm1', 1);

      expect(result.ok, isTrue);
      expect(log.single.method, 'DELETE');
      expect(log.single.url.path, '/api/v1/channels/c1/polls/m1/answers/1/@me');
      final message = result.data as AccordMessage;
      expect(message.poll?.hasMyVote, isFalse);
      expect(message.poll?.answers.first.votes, 2);
    });

    test('expire POSTs /expire and does not retry on 429', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData(
          _pollMessageJson(poll: _pollJson(closed: true)),
        ),
      );
      final result = await PollsApi(rest).expire('c1', 'm1');

      expect(result.ok, isTrue);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/v1/channels/c1/polls/m1/expire');
      final message = result.data as AccordMessage;
      expect(message.poll?.closed, isTrue);

      final limitedLog = <CapturedRequest>[];
      final limitedRest = mockRest(
        log: limitedLog,
        responder: (_) => jsonError('rate_limited', 'Try later', status: 429),
      );
      final limited = await PollsApi(limitedRest).expire('c1', 'm1');
      expect(limited.ok, isFalse);
      expect(limitedLog, hasLength(1));
    });
  });
}
