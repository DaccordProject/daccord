import 'package:accordkit/accordkit.dart';
import 'package:test/test.dart';

import 'support/test_helpers.dart';

Map<String, dynamic> _hookJson({
  String id = 'w1',
  String channelId = 'c1',
  String? token = 'secret-w1',
  String? avatar = '/cdn/avatars/u-w1/abc.png',
}) =>
    {
      'id': id,
      'space_id': 's1',
      'channel_id': channelId,
      'user_id': 'u-$id',
      'creator_id': 'u-creator',
      'name': 'Sonarr',
      'avatar': avatar,
      if (token != null) 'token': token,
      'created_at': '2026-10-22T12:00:00Z',
    };

void main() {
  group('AccordWebhook model', () {
    test('parses JSON, builds executeUrl, and masks token in maskedExecuteUrl',
        () {
      final hook = AccordWebhook.fromJson(_hookJson());
      expect(hook.id, 'w1');
      expect(hook.spaceId, 's1');
      expect(hook.channelId, 'c1');
      expect(hook.userId, 'u-w1');
      expect(hook.creatorId, 'u-creator');
      expect(hook.name, 'Sonarr');
      expect(hook.avatar, '/cdn/avatars/u-w1/abc.png');
      expect(hook.token, 'secret-w1');
      expect(hook.hasToken, isTrue);

      expect(
        hook.executeUrl('https://chat.example/api/v1/'),
        'https://chat.example/api/v1/webhooks/w1/secret-w1',
      );
      expect(
        hook.executeUrl('https://chat.example/api/v1'),
        'https://chat.example/api/v1/webhooks/w1/secret-w1',
      );

      final masked = hook.maskedExecuteUrl('https://chat.example/api/v1/');
      expect(masked, 'https://chat.example/api/v1/webhooks/w1/••••••••');
      expect(masked, isNot(contains('secret-w1')));

      final roundTripped = AccordWebhook.fromJson(hook.toJson());
      expect(roundTripped.id, hook.id);
      expect(roundTripped.token, hook.token);
      expect(roundTripped.avatar, hook.avatar);
    });

    test('handles missing or empty token safely', () {
      final withoutToken = AccordWebhook.fromJson(_hookJson(token: null));
      expect(withoutToken.hasToken, isFalse);
      expect(withoutToken.executeUrl('https://chat.example/api/v1'), isNull);
      expect(withoutToken.toJson().containsKey('token'), isFalse);

      final emptyToken = AccordWebhook.fromJson(_hookJson(token: ''));
      expect(emptyToken.hasToken, isFalse);
      expect(emptyToken.executeUrl('https://chat.example/api/v1'), isNull);
    });
  });

  group('AccordMessage webhook author fields', () {
    test('parses and serializes webhook_author name and avatar', () {
      final msg = AccordMessage.fromJson({
        'id': 'm1',
        'channel_id': 'c1',
        'author_id': 'u-w1',
        'content': 'Episode grabbed',
        'webhook_id': 'w1',
        'webhook_author': {
          'name': 'Sonarr (4K)',
          'avatar': '/cdn/avatars/custom.png',
        },
      });
      expect(msg.webhookId, 'w1');
      expect(msg.webhookAuthorName, 'Sonarr (4K)');
      expect(msg.webhookAuthorAvatar, '/cdn/avatars/custom.png');
      expect(msg.toJson()['webhook_id'], 'w1');
      expect(msg.toJson()['webhook_author'], {
        'name': 'Sonarr (4K)',
        'avatar': '/cdn/avatars/custom.png',
      });
    });

    test('falls back to avatar_url and omits webhook_author when absent', () {
      final withAvatarUrl = AccordMessage.fromJson({
        'id': 'm2',
        'channel_id': 'c1',
        'author_id': 'u-w1',
        'content': 'Deploy finished',
        'webhook_id': 'w1',
        'webhook_author': {
          'name': 'CI Bot',
          'avatar_url': '/cdn/avatars/ci.png',
        },
      });
      expect(withAvatarUrl.webhookAuthorName, 'CI Bot');
      expect(withAvatarUrl.webhookAuthorAvatar, '/cdn/avatars/ci.png');

      final nameOnly = AccordMessage.fromJson({
        'id': 'm3',
        'channel_id': 'c1',
        'author_id': 'u-w1',
        'content': 'Alert',
        'webhook_id': 'w1',
        'webhook_author': {'name': 'Prometheus'},
      });
      expect(nameOnly.toJson()['webhook_author'], {'name': 'Prometheus'});

      final regular = AccordMessage.fromJson({
        'id': 'm4',
        'channel_id': 'c1',
        'author_id': 'u1',
        'content': 'hello',
      });
      expect(regular.webhookAuthorName, isNull);
      expect(regular.webhookAuthorAvatar, isNull);
      expect(regular.toJson().containsKey('webhook_author'), isFalse);
    });
  });

  group('WebhooksApi', () {
    late List<CapturedRequest> log;
    late AccordRest rest;

    CapturedRequest req() => log.single;

    setUp(() {
      log = <CapturedRequest>[];
    });

    test('listForSpace fetches and deserializes webhooks', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData([_hookJson()]),
      );
      final result = await WebhooksApi(rest).listForSpace('s1');
      expect(req().method, 'GET');
      expect(req().url.path, '/api/v1/spaces/s1/webhooks');
      expect(result.ok, isTrue);
      final list = result.data as List;
      expect(list.single, isA<AccordWebhook>());
      expect((list.single as AccordWebhook).name, 'Sonarr');
    });

    test('listForChannel fetches channel webhooks', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData([_hookJson(channelId: 'c2')]),
      );
      final result = await WebhooksApi(rest).listForChannel('c2');
      expect(req().method, 'GET');
      expect(req().url.path, '/api/v1/channels/c2/webhooks');
      expect(((result.data as List).single as AccordWebhook).channelId, 'c2');
    });

    test('fetch retrieves a single webhook', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData(_hookJson()),
      );
      final result = await WebhooksApi(rest).fetch('w1');
      expect(req().method, 'GET');
      expect(req().url.path, '/api/v1/webhooks/w1');
      expect((result.data as AccordWebhook).id, 'w1');
    });

    test('create posts name and optional avatar', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData(_hookJson(id: 'w2')),
      );
      final result = await WebhooksApi(rest).create(
        'c1',
        name: 'Build Alerts',
        avatar: 'data:image/png;base64,AA==',
      );
      expect(req().method, 'POST');
      expect(req().url.path, '/api/v1/channels/c1/webhooks');
      expect(req().jsonBody, {
        'name': 'Build Alerts',
        'avatar': 'data:image/png;base64,AA==',
      });
      expect((result.data as AccordWebhook).id, 'w2');
    });

    test('update patches only supplied fields including avatar removal',
        () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData(_hookJson(channelId: 'c2', avatar: null)),
      );
      final result = await WebhooksApi(rest).update(
        'w1',
        name: 'Renamed',
        channelId: 'c2',
        avatar: '',
      );
      expect(req().method, 'PATCH');
      expect(req().url.path, '/api/v1/webhooks/w1');
      expect(req().jsonBody, {
        'name': 'Renamed',
        'channel_id': 'c2',
        'avatar': '',
      });
      expect((result.data as AccordWebhook).channelId, 'c2');
    });

    test('delete issues DELETE request', () async {
      rest = mockRest(log: log, responder: (_) => jsonData(null));
      final result = await WebhooksApi(rest).delete('w1');
      expect(req().method, 'DELETE');
      expect(req().url.path, '/api/v1/webhooks/w1');
      expect(result.ok, isTrue);
    });

    test('AccordClient exposes webhooks API', () {
      final client = AccordClient(baseUrl: 'https://example.test');
      addTearDown(client.dispose);
      expect(client.webhooks, isA<WebhooksApi>());
    });
  });
}
