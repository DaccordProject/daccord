import 'package:bonfire/features/server/utils/server_uri.dart';
import 'package:bonfire/shared/utils/in_app_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(_opened.clear);
  tearDown(() => InAppLinks.unregister(_record));

  test('messageLink round-trips through the deep-link parser', () {
    final link = messageLink(spaceId: '11', channelId: '22', messageId: '33');
    expect(link, 'daccord://navigate/11/22?msg=33');
    final parsed = ServerUri.parseDeepLink(link)!;
    expect(parsed.route, 'navigate');
    expect(parsed.spaceId, '11');
    expect(parsed.channelId, '22');
    expect(parsed.messageId, '33');
  });

  test('messageLink encodes federated qualified ids cleanly', () {
    final link = messageLink(
      spaceId: '11@remote.example',
      channelId: '22@remote.example',
      messageId: '33@remote.example',
    );
    final parsed = ServerUri.parseDeepLink(link)!;
    expect(parsed.route, 'navigate');
    expect(parsed.spaceId, '11@remote.example');
    expect(parsed.channelId, '22@remote.example');
    expect(parsed.messageId, '33@remote.example');
  });

  test('channelLink round-trips through the deep-link parser', () {
    final link = channelLink(spaceId: '11', channelId: '22');
    expect(link, 'daccord://navigate/11/22');
    final parsed = ServerUri.parseDeepLink(link)!;
    expect(parsed.route, 'navigate');
    expect(parsed.spaceId, '11');
    expect(parsed.channelId, '22');
    expect(parsed.messageId, isNull);
  });

  test('daccord://navigate links open in the app once a handler is installed', () {
    expect(InAppLinks.open('daccord://navigate/1/2?msg=3'), isFalse);
    InAppLinks.register(_record);
    expect(InAppLinks.open('daccord://navigate/1/2?msg=3'), isTrue);
    expect(_opened.last.toString(), 'daccord://navigate/1/2?msg=3');

    expect(InAppLinks.open('daccord://navigate/1/2'), isTrue);
    expect(_opened.last.toString(), 'daccord://navigate/1/2');
  });

  test('non-navigate daccord:// links are not auto-dispatched in-app', () {
    InAppLinks.register(_record);
    expect(InAppLinks.open('daccord://invite/abc123@chat.example'), isFalse);
    expect(
      InAppLinks.open('daccord://connect/chat.example?token=secret'),
      isFalse,
    );
    expect(InAppLinks.open('daccord://federate/1@remote.example'), isFalse);
    expect(InAppLinks.open('daccord://navigate/'), isFalse);
    expect(_opened, isEmpty);
  });

  test('external links are left to the external opener', () {
    InAppLinks.register(_record);
    expect(InAppLinks.open('https://example.com'), isFalse);
    expect(_opened, isEmpty);
  });

  test('unregistering another handler keeps the installed one', () {
    InAppLinks.register(_record);
    InAppLinks.unregister(_other);
    expect(InAppLinks.open('daccord://navigate/1'), isTrue);
    expect(_opened.single.toString(), 'daccord://navigate/1');
  });
}

final _opened = <Uri>[];
void _record(Uri uri) => _opened.add(uri);
void _other(Uri uri) {}
