import 'package:accordkit/accordkit.dart';
import 'package:test/test.dart';

import 'support/test_helpers.dart';

Map<String, dynamic> _sampleEventJson({
  Object id = 'e1',
  Object spaceId = 's1',
  String name = 'Movie night',
  String entityType = 'voice',
  String status = 'scheduled',
  String startTime = '2026-11-01T19:00:00+00:00',
  String? endTime,
  String? channelId = 'v1',
  String? location,
  int userCount = 3,
  Object? interested = true,
}) => {
  'id': id,
  'space_id': spaceId,
  'name': name,
  'entity_type': entityType,
  'status': status,
  'start_time': startTime,
  'end_time': endTime,
  'channel_id': channelId,
  'creator_id': 'u1',
  'description': 'Popcorn time',
  'location': location,
  'image': '/cdn/banners/event-e1.png',
  'created_at': '2026-10-20T12:00:00+00:00',
  'user_count': userCount,
  if (interested != null) 'interested': interested,
};

void main() {
  group('AccordScheduledEvent', () {
    test('fromJson parses voice event and coerces numeric snowflakes', () {
      final event = AccordScheduledEvent.fromJson(
        _sampleEventJson(
          id: 12345,
          spaceId: 67890,
          endTime: '2026-11-01T21:00:00+00:00',
        ),
      );
      expect(event.id, '12345');
      expect(event.spaceId, '67890');
      expect(event.name, 'Movie night');
      expect(event.isVoice, isTrue);
      expect(event.isExternal, isFalse);
      expect(event.isScheduled, isTrue);
      expect(event.isActive, isFalse);
      expect(event.channelId, 'v1');
      expect(event.creatorId, 'u1');
      expect(event.image, '/cdn/banners/event-e1.png');
      expect(event.createdAt, '2026-10-20T12:00:00+00:00');
      expect(event.userCount, 3);
      expect(event.interested, isTrue);
      expect(event.start, DateTime.utc(2026, 11, 1, 19));
      expect(event.end, DateTime.utc(2026, 11, 1, 21));
    });

    test('fromJson handles external event and omitted interested flag', () {
      final event = AccordScheduledEvent.fromJson(
        _sampleEventJson(
          entityType: 'external',
          status: 'active',
          channelId: null,
          location: 'Community Hall',
          interested: null,
        ),
      );
      expect(event.isExternal, isTrue);
      expect(event.isVoice, isFalse);
      expect(event.isActive, isTrue);
      expect(event.location, 'Community Hall');
      expect(event.interested, isNull);
      expect(event.toJson().containsKey('interested'), isFalse);
    });

    test('copyWith and toJson preserve fields', () {
      final event = AccordScheduledEvent.fromJson(_sampleEventJson());
      final updated = event.copyWith(
        status: 'active',
        userCount: 5,
        interested: false,
      );
      expect(updated.isActive, isTrue);
      expect(updated.userCount, 5);
      expect(updated.interested, isFalse);
      expect(updated.toJson()['status'], 'active');
      expect(updated.toJson()['user_count'], 5);
      expect(updated.toJson()['interested'], isFalse);
    });
  });

  group('EventsApi', () {
    late List<CapturedRequest> log;

    setUp(() {
      log = <CapturedRequest>[];
    });

    test('list deserializes array of scheduled events', () async {
      final api = EventsApi(
        mockRest(
          log: log,
          responder: (_) => jsonData([_sampleEventJson()]),
        ),
      );
      final result = await api.list('s1');
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/spaces/s1/events');
      final events = result.data as List;
      expect(events.single, isA<AccordScheduledEvent>());
      expect((events.single as AccordScheduledEvent).id, 'e1');
    });

    test('get fetches single event', () async {
      final api = EventsApi(
        mockRest(
          log: log,
          responder: (_) => jsonData(_sampleEventJson()),
        ),
      );
      final result = await api.get('s1', 'e1');
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/spaces/s1/events/e1');
      expect((result.data as AccordScheduledEvent).name, 'Movie night');
    });

    test('create posts payload and deserializes event', () async {
      final api = EventsApi(
        mockRest(
          log: log,
          responder: (_) => jsonData(_sampleEventJson()),
        ),
      );
      final body = {
        'name': 'Movie night',
        'entity_type': 'voice',
        'channel_id': 'v1',
        'start_time': '2026-11-01T19:00:00.000Z',
      };
      final result = await api.create('s1', body);
      expect(result.ok, isTrue);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/v1/spaces/s1/events');
      expect(log.single.jsonBody, body);
      expect(result.data, isA<AccordScheduledEvent>());
    });

    test('update patches event fields or status', () async {
      final api = EventsApi(
        mockRest(
          log: log,
          responder: (_) => jsonData(_sampleEventJson(status: 'active')),
        ),
      );
      final result = await api.update('s1', 'e1', {'status': 'active'});
      expect(result.ok, isTrue);
      expect(log.single.method, 'PATCH');
      expect(log.single.url.path, '/api/v1/spaces/s1/events/e1');
      expect(log.single.jsonBody, {'status': 'active'});
      expect((result.data as AccordScheduledEvent).isActive, isTrue);
    });

    test('delete sends DELETE request', () async {
      final api = EventsApi(
        mockRest(log: log, responder: (_) => jsonData(null)),
      );
      final result = await api.delete('s1', 'e1');
      expect(result.ok, isTrue);
      expect(log.single.method, 'DELETE');
      expect(log.single.url.path, '/api/v1/spaces/s1/events/e1');
    });

    test('setInterested sends PUT for true and DELETE for false', () async {
      final api = EventsApi(
        mockRest(
          log: log,
          responder: (req) => jsonData(
            _sampleEventJson(interested: req.method == 'PUT'),
          ),
        ),
      );
      final added = await api.setInterested('s1', 'e1', true);
      final removed = await api.setInterested('s1', 'e1', false);
      expect(log[0].method, 'PUT');
      expect(log[0].url.path, '/api/v1/spaces/s1/events/e1/users/@me');
      expect((added.data as AccordScheduledEvent).interested, isTrue);
      expect(log[1].method, 'DELETE');
      expect(log[1].url.path, '/api/v1/spaces/s1/events/e1/users/@me');
      expect((removed.data as AccordScheduledEvent).interested, isFalse);
    });

    test('users requests interested user ids', () async {
      final api = EventsApi(
        mockRest(log: log, responder: (_) => jsonData(['u1', 'u2'])),
      );
      final result = await api.users('s1', 'e1');
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/spaces/s1/events/e1/users');
      expect(result.data, ['u1', 'u2']);
    });

    test('AccordClient exposes events endpoint', () {
      final client = AccordClient(token: 't', baseUrl: 'https://example.test');
      addTearDown(client.dispose);
      expect(client.events, isA<EventsApi>());
    });
  });
}
