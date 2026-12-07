import 'package:bonfire/features/spaces/utils/web_channel_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildWebChannelRouteUri', () {
    test('builds /spaces query URI with space and channel', () {
      final uri = buildWebChannelRouteUri(
        spaceId: 'space-1',
        channelId: 'chan-2',
      );
      expect(uri, isNotNull);
      expect(uri!.path, '/spaces');
      expect(uri.queryParameters, {'space': 'space-1', 'channel': 'chan-2'});
      expect(uri.toString(), '/spaces?space=space-1&channel=chan-2');
    });

    test('trims surrounding whitespace and rejects blank ids', () {
      expect(
        buildWebChannelRouteUri(spaceId: ' s1 ', channelId: ' c1 ')?.toString(),
        '/spaces?space=s1&channel=c1',
      );
      expect(buildWebChannelRouteUri(spaceId: '', channelId: 'c1'), isNull);
      expect(buildWebChannelRouteUri(spaceId: 's1', channelId: '   '), isNull);
    });
  });

  group('isSameWebChannelRoute', () {
    final target = buildWebChannelRouteUri(spaceId: 's1', channelId: 'c1')!;

    test('matches exact /spaces, hosted subpaths, and trailing slashes', () {
      expect(
        isSameWebChannelRoute(
          current: Uri.parse('https://chat.example/spaces?space=s1&channel=c1'),
          target: target,
        ),
        isTrue,
      );
      expect(
        isSameWebChannelRoute(
          current: Uri.parse(
            'https://chat.example/app/spaces?space=s1&channel=c1',
          ),
          target: target,
        ),
        isTrue,
      );
      expect(
        isSameWebChannelRoute(
          current: Uri.parse(
            'https://chat.example/spaces/?space=s1&channel=c1&message=m9',
          ),
          target: target,
        ),
        isTrue,
      );
    });

    test('rejects different paths or channel/space parameters', () {
      expect(
        isSameWebChannelRoute(
          current: Uri.parse(
            'https://chat.example/myspaces?space=s1&channel=c1',
          ),
          target: target,
        ),
        isFalse,
      );
      expect(
        isSameWebChannelRoute(
          current: Uri.parse('https://chat.example/spaces?space=s1&channel=c2'),
          target: target,
        ),
        isFalse,
      );
      expect(
        isSameWebChannelRoute(
          current: Uri.parse('https://chat.example/spaces'),
          target: target,
        ),
        isFalse,
      );
    });
  });

  group('syncWebChannelUrl', () {
    test('emits push and replace route updates when channel changes', () {
      final updates = <(Uri uri, bool replace)>[];

      final pushed = syncWebChannelUrl(
        spaceId: 's1',
        channelId: 'c2',
        currentUri: Uri.parse(
          'https://chat.example/spaces?space=s1&channel=c1',
        ),
        onUpdate: (uri, {required replace}) => updates.add((uri, replace)),
      );
      expect(pushed, isTrue);
      expect(updates, [(Uri.parse('/spaces?space=s1&channel=c2'), false)]);

      final replaced = syncWebChannelUrl(
        spaceId: 's1',
        channelId: 'c1',
        replace: true,
        currentUri: Uri.parse('https://chat.example/spaces'),
        onUpdate: (uri, {required replace}) => updates.add((uri, replace)),
      );
      expect(replaced, isTrue);
      expect(updates.last, (Uri.parse('/spaces?space=s1&channel=c1'), true));
    });

    test('skips duplicate history entries when URL already matches', () {
      var called = false;
      final synced = syncWebChannelUrl(
        spaceId: 's1',
        channelId: 'c1',
        currentUri: Uri.parse(
          'https://chat.example/spaces?space=s1&channel=c1',
        ),
        onUpdate: (_, {required replace}) => called = true,
      );
      expect(synced, isFalse);
      expect(called, isFalse);
    });

    test('no-ops cleanly on non-web targets and blank identifiers', () {
      expect(syncWebChannelUrl(spaceId: 's1', channelId: 'c1'), isFalse);
      expect(
        syncWebChannelUrl(
          spaceId: '',
          channelId: 'c1',
          onUpdate: (_, {required replace}) => fail('must not update'),
        ),
        isFalse,
      );
    });
  });
}
