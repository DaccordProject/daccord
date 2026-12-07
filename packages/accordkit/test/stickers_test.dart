import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:test/test.dart';

import 'support/fake_gateway_connection.dart';
import 'support/test_helpers.dart';

Future<void> _pump([int times = 2]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('AccordSticker model', () {
    test('parses all fields and serializes back to json', () {
      final sticker = AccordSticker.fromJson({
        'id': 'st-1',
        'space_id': 'sp-1',
        'name': 'Party',
        'description': 'Celebration time',
        'tags': '🎉',
        'image': '/cdn/emojis/sp-1/sticker-st-1.webp',
        'format': 'webp',
      });

      expect(sticker.id, 'st-1');
      expect(sticker.spaceId, 'sp-1');
      expect(sticker.name, 'Party');
      expect(sticker.description, 'Celebration time');
      expect(sticker.tags, '🎉');
      expect(sticker.image, '/cdn/emojis/sp-1/sticker-st-1.webp');
      expect(sticker.format, 'webp');

      expect(sticker.toJson(), {
        'id': 'st-1',
        'name': 'Party',
        'space_id': 'sp-1',
        'description': 'Celebration time',
        'tags': '🎉',
        'image': '/cdn/emojis/sp-1/sticker-st-1.webp',
        'format': 'webp',
      });
    });

    test('handles deleted sticker with null image and defaults format to png',
        () {
      final sticker = AccordSticker.fromJson({
        'id': 'st-2',
        'name': 'Gone',
        'image': null,
      });

      expect(sticker.spaceId, isNull);
      expect(sticker.image, isNull);
      expect(sticker.format, 'png');
      expect(sticker.toJson(), {
        'id': 'st-2',
        'name': 'Gone',
        'image': null,
        'format': 'png',
      });
    });

    test('AccordMessage round-trips stickers array', () {
      final message = AccordMessage.fromJson({
        'id': 'm-1',
        'channel_id': 'c-1',
        'author_id': 'u-1',
        'content': '',
        'stickers': [
          {
            'id': 'st-1',
            'name': 'Party',
            'image': '/cdn/emojis/s1/sticker-st-1.png',
            'format': 'png',
          },
        ],
      });

      expect(message.stickers, hasLength(1));
      expect(message.stickers.single.id, 'st-1');
      expect(message.stickers.single.name, 'Party');
      expect(message.toJson()['stickers'], hasLength(1));

      final empty = AccordMessage(id: 'm-2');
      expect(empty.stickers, isEmpty);
      expect(empty.toJson().containsKey('stickers'), isFalse);
    });
  });

  group('StickersApi', () {
    late List<CapturedRequest> log;

    setUp(() {
      log = <CapturedRequest>[];
    });

    test('list fetches and deserializes space stickers', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData([
          {
            'id': 'st-1',
            'space_id': 'sp-1',
            'name': 'Wave',
            'image': '/cdn/emojis/sp-1/sticker-st-1.png',
            'format': 'png',
          },
        ]),
      );

      final result = await StickersApi(rest).list('sp-1');
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/spaces/sp-1/stickers');
      final list = result.data as List;
      expect(list.single, isA<AccordSticker>());
      expect((list.single as AccordSticker).name, 'Wave');
    });

    test('create posts sticker payload and deserializes result', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData({
          'id': 'st-2',
          'space_id': 'sp-1',
          'name': 'Dance',
          'description': 'Boogie',
          'tags': '🕺',
          'image': '/cdn/emojis/sp-1/sticker-st-2.gif',
          'format': 'gif',
        }),
      );

      final result = await StickersApi(rest).create(
        'sp-1',
        name: 'Dance',
        image: 'data:image/gif;base64,R0lGODlh',
        description: 'Boogie',
        tags: '🕺',
      );
      expect(result.ok, isTrue);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/v1/spaces/sp-1/stickers');
      expect(log.single.jsonBody, {
        'name': 'Dance',
        'image': 'data:image/gif;base64,R0lGODlh',
        'description': 'Boogie',
        'tags': '🕺',
      });
      expect((result.data as AccordSticker).format, 'gif');
    });

    test('update patches only provided fields', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData({
          'id': 'st-2',
          'space_id': 'sp-1',
          'name': 'Renamed',
          'image': '/cdn/emojis/sp-1/sticker-st-2.gif',
          'format': 'gif',
        }),
      );

      final result =
          await StickersApi(rest).update('sp-1', 'st-2', name: 'Renamed');
      expect(result.ok, isTrue);
      expect(log.single.method, 'PATCH');
      expect(log.single.url.path, '/api/v1/spaces/sp-1/stickers/st-2');
      expect(log.single.jsonBody, {'name': 'Renamed'});
      expect((result.data as AccordSticker).name, 'Renamed');
    });

    test('delete sends DELETE to sticker endpoint', () async {
      final rest = mockRest(log: log, responder: (_) => jsonData(null));
      final result = await StickersApi(rest).delete('sp-1', 'st-2');
      expect(result.ok, isTrue);
      expect(log.single.method, 'DELETE');
      expect(log.single.url.path, '/api/v1/spaces/sp-1/stickers/st-2');
    });

    test('send posts sticker to channel with optional reply_to', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData({
          'id': 'msg-1',
          'channel_id': 'ch-1',
          'author_id': 'u-1',
          'content': '',
          'reply_to': 'msg-0',
          'stickers': [
            {
              'id': 'st-2',
              'name': 'Dance',
              'image': '/cdn/emojis/sp-1/sticker-st-2.gif',
              'format': 'gif',
            },
          ],
        }),
      );

      final result =
          await StickersApi(rest).send('ch-1', 'st-2', replyTo: 'msg-0');
      expect(result.ok, isTrue);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/v1/channels/ch-1/stickers/st-2');
      expect(log.single.jsonBody, {'reply_to': 'msg-0'});
      final msg = result.data as AccordMessage;
      expect(msg.replyTo, 'msg-0');
      expect(msg.stickers.single.id, 'st-2');
    });

    test('AccordClient exposes StickersApi and forwards sticker gateway events',
        () async {
      final factory = FakeConnectionFactory();
      final client = AccordClient(
        token: 'tok',
        baseUrl: 'https://example.test',
        gatewayUrl: 'wss://example.test/ws',
        connectionFactory: factory.call,
        sleep: (_) async {},
      );
      addTearDown(client.dispose);

      expect(client.stickers, isA<StickersApi>());

      final created = <AccordSticker>[];
      final updated = <AccordSticker>[];
      final deleted = <Map<String, dynamic>>[];
      client.onStickerCreate.listen(created.add);
      client.onStickerUpdate.listen(updated.add);
      client.onStickerDelete.listen(deleted.add);

      client.login();
      await _pump();
      factory.last.receive(jsonEncode({
        'op': GatewayOpcodes.event,
        'type': 'sticker.create',
        'data': {
          'id': 'st-1',
          'space_id': 'sp-1',
          'name': 'Hi',
          'image': '/cdn/emojis/sp-1/sticker-st-1.png',
          'format': 'png',
        },
      }));
      factory.last.receive(jsonEncode({
        'op': GatewayOpcodes.event,
        'type': 'sticker.update',
        'data': {
          'id': 'st-1',
          'space_id': 'sp-1',
          'name': 'Hello',
          'image': '/cdn/emojis/sp-1/sticker-st-1.png',
          'format': 'png',
        },
      }));
      factory.last.receive(jsonEncode({
        'op': GatewayOpcodes.event,
        'type': 'sticker.delete',
        'data': {'id': 'st-1', 'space_id': 'sp-1'},
      }));
      await _pump();

      expect(created.single.name, 'Hi');
      expect(updated.single.name, 'Hello');
      expect(deleted.single['id'], 'st-1');
    });
  });
}
