import 'dart:async';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/read_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late ProviderContainer container;
  late ReadStateController reads;
  final provider = readStateControllerProvider;
  setUp(() {
    container = ProviderContainer();
    reads = container.read(provider('server').notifier);
  });
  tearDown(() => container.dispose());

  ReadStateSnapshot snapshot() => container.read(provider('server'));
  void receive(String id, {bool mention = true}) {
    if (reads.receiveMessage('channel', id)) {
      reads.markUnread('channel', messageId: id, isMention: mention);
    }
  }

  AccordClient client(Future<http.Response> Function(http.Request) handler) {
    final result = AccordClient(
      baseUrl: 'https://example.test',
      httpClient: MockClient(handler),
    );
    addTearDown(result.dispose);
    return result;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('replay cannot double-count mentions or undo a remote read', () {
    receive('10');
    receive('10');
    expect(snapshot().mentionCount('channel'), 1);
    reads.applyRemoteRead('channel', '10');
    expect(snapshot().isUnread('channel'), isFalse);
    expect(reads.receiveMessage('channel', '10'), isFalse);
    receive('11');
    expect(snapshot().mentionCount('channel'), 1);
  });

  test('delayed remote acknowledgement preserves newer mentions', () {
    receive('9');
    receive('10');
    reads.applyRemoteRead('channel', '9');
    expect(snapshot().isUnread('channel'), isTrue);
    expect(snapshot().mentionCount('channel'), 1);
    reads.applyRemoteRead('channel', '8');
    expect(snapshot().mentionCount('channel'), 1);
    reads.applyRemoteRead('channel', '10');
    expect(snapshot().isUnread('channel'), isFalse);
  });

  test('READY positions suppress replay and retain newer unread', () {
    reads.hydrate(const [
      ReadEntry(
        channelId: 'channel',
        lastMessageId: '20',
        lastReadMessageId: '10',
        mentions: 2,
      ),
    ]);
    expect(reads.receiveMessage('channel', '20'), isFalse);
    reads.applyRemoteRead('channel', '15');
    expect(snapshot().isUnread('channel'), isTrue);
    reads.applyRemoteRead('channel', '20');
    expect(snapshot().isUnread('channel'), isFalse);
  });

  test(
    'acknowledgements serialize and coalesce to the newest message',
    () async {
      final requests = <String>[];
      final first = Completer<http.Response>();
      final api = client((request) async {
        requests.add(jsonDecode(request.body)['message_id'] as String);
        if (requests.length == 1) return first.future;
        return http.Response('{"data":null}', 200);
      });
      receive('9');
      reads.acknowledge(api, 'channel', '9');
      reads.acknowledge(api, 'channel', '10');
      reads.acknowledge(api, 'channel', '11');
      await settle();
      expect(requests, ['9']);
      first.complete(http.Response('{"data":null}', 200));
      await settle();
      expect(requests, ['9', '11']);
      reads.acknowledge(api, 'channel', '10');
      reads.acknowledge(api, 'channel', '11');
      await settle();
      expect(requests, ['9', '11']);
    },
  );

  test('failed ack retries on reconnect and stale READY stays read', () async {
    var fail = true;
    final requests = <String>[];
    final api = client((request) async {
      requests.add(jsonDecode(request.body)['message_id'] as String);
      return http.Response('{"data":null}', fail ? 403 : 200);
    });
    receive('20');
    reads.acknowledge(api, 'channel', '20');
    await settle();
    reads.hydrate(const [
      ReadEntry(
        channelId: 'channel',
        lastMessageId: '20',
        lastReadMessageId: '10',
      ),
    ]);
    expect(snapshot().isUnread('channel'), isFalse);
    fail = false;
    reads.retryPending(api);
    await settle();
    expect(requests, ['20', '20']);
    reads.hydrate(const [
      ReadEntry(
        channelId: 'channel',
        lastMessageId: '21',
        lastReadMessageId: '20',
      ),
    ]);
    expect(snapshot().isUnread('channel'), isTrue);
  });

  test('snowflakes compare exactly across digit lengths and web precision', () {
    expect(compareMessageIds('10', '9'), greaterThan(0));
    expect(
      compareMessageIds('9007199254740993', '9007199254740992'),
      greaterThan(0),
    );
  });

  test(
    'mark unread rewinds, holds against automatic reads, then releases',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final api = client((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"data":null}', 200);
      });
      receive('10', mention: false);
      receive('11', mention: false);
      reads.acknowledge(api, 'channel', '11');
      await settle();
      expect(snapshot().isUnread('channel'), isFalse);

      final ok = await reads.markUnreadFrom(
        api,
        'channel',
        '10',
        spaceId: 'space',
      );
      expect(ok, isTrue);
      expect(snapshot().isUnread('channel'), isTrue);
      expect(snapshot().entries['channel']?.spaceId, 'space');
      expect(bodies.last, {'message_id': '10', 'manual': true});

      // Automatic reads from the open pane are ignored while held...
      reads.acknowledge(api, 'channel', '11');
      await settle();
      expect(snapshot().isUnread('channel'), isTrue);
      expect(reads.isHeld('channel'), isTrue);

      // ...until the user leaves the channel.
      reads.releaseHold('channel');
      reads.acknowledge(api, 'channel', '11');
      await settle();
      expect(snapshot().isUnread('channel'), isFalse);
      expect(bodies.last, {'message_id': '11'});
    },
  );

  test(
    'explicit acknowledge with releaseHold clears a held channel',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final api = client((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"data":null}', 200);
      });
      receive('10', mention: false);
      receive('11', mention: false);
      await reads.markUnreadFrom(api, 'channel', '10');
      expect(reads.isHeld('channel'), isTrue);
      expect(snapshot().isUnread('channel'), isTrue);

      reads.acknowledge(api, 'channel', '11', releaseHold: true);
      await settle();
      expect(reads.isHeld('channel'), isFalse);
      expect(snapshot().isUnread('channel'), isFalse);
      expect(bodies.last, {'message_id': '11'});
    },
  );

  test('a remote mark unread moves the read position back', () {
    reads.markUnread('channel', spaceId: 'space', messageId: '20');
    reads.applyRemoteRead('channel', '20');
    expect(snapshot().isUnread('channel'), isFalse);
    reads.applyRemoteUnread('channel', '19');
    expect(snapshot().isUnread('channel'), isTrue);
    expect(snapshot().entries['channel']?.spaceId, 'space');
    // And a plain remote read clears it again.
    reads.applyRemoteRead('channel', '20');
    expect(snapshot().isUnread('channel'), isFalse);
  });

  test('remote mark unread works even before a local latest message is known', () {
    reads.applyRemoteUnread('channel', '0', spaceId: 'space');
    expect(snapshot().isUnread('channel'), isTrue);
    expect(snapshot().entries['channel']?.spaceId, 'space');
    // An older out-of-order remote read cannot clear a newer manual unread.
    reads.applyRemoteUnread('channel', '10', spaceId: 'space');
    reads.applyRemoteRead('channel', '9');
    expect(snapshot().isUnread('channel'), isTrue);
    // A newer remote read clears it.
    reads.applyRemoteRead('channel', '11');
    expect(snapshot().isUnread('channel'), isFalse);
  });

  test(
    'degrades gracefully when an older server rejects manual ack',
    () async {
      var requests = 0;
      final api = client((request) async {
        requests++;
        return http.Response('{"error":"invalid message_id"}', 400);
      });
      receive('10', mention: false);
      reads.applyRemoteRead('channel', '10');
      expect(snapshot().isUnread('channel'), isFalse);

      final ok = await reads.markUnreadFrom(api, 'channel', '0');
      await settle();
      expect(ok, isFalse);
      // Local device still keeps the channel unread without retrying endlessly.
      expect(snapshot().isUnread('channel'), isTrue);
      expect(requests, 1);

      // Reconnecting against the older server (which dropped the rewind)
      // reconciles cleanly back to read.
      reads.hydrate(const []);
      expect(snapshot().isUnread('channel'), isFalse);
    },
  );

  test(
    'READY after offline manual mark-unread rewinds when no ack is pending',
    () {
      receive('20', mention: false);
      reads.applyRemoteRead('channel', '20');
      expect(snapshot().isUnread('channel'), isFalse);

      reads.hydrate(const [
        ReadEntry(
          channelId: 'channel',
          spaceId: 'space',
          lastMessageId: '20',
          lastReadMessageId: '10',
        ),
      ]);
      expect(snapshot().isUnread('channel'), isTrue);
    },
  );
}
