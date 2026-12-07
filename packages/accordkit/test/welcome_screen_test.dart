import 'package:accordkit/accordkit.dart';
import 'package:test/test.dart';
import 'support/test_helpers.dart';

void main() {
  group('AccordWelcomeScreen models', () {
    test('round-trips screen and channel JSON with and without emoji', () {
      final screen = AccordWelcomeScreen.fromJson({
        'enabled': true,
        'description': 'Welcome aboard',
        'channels': [
          {'channel_id': 'c1', 'description': 'Introduce yourself', 'emoji': '👋'},
          {'channel_id': 'c2', 'description': 'Ask questions'},
        ],
      });

      expect(screen.enabled, isTrue);
      expect(screen.description, 'Welcome aboard');
      expect(screen.channels, hasLength(2));
      expect(screen.channels[0].channelId, 'c1');
      expect(screen.channels[0].description, 'Introduce yourself');
      expect(screen.channels[0].emoji, '👋');
      expect(screen.channels[1].channelId, 'c2');
      expect(screen.channels[1].emoji, isNull);

      expect(screen.toJson(), {
        'enabled': true,
        'description': 'Welcome aboard',
        'channels': [
          {'channel_id': 'c1', 'description': 'Introduce yourself', 'emoji': '👋'},
          {'channel_id': 'c2', 'description': 'Ask questions'},
        ],
      });
    });

    test('coerces missing fields and skips non-map channel entries', () {
      final screen = AccordWelcomeScreen.fromJson({
        'channels': [
          'invalid',
          {'channel_id': 42, 'description': 'General chat'},
        ],
      });

      expect(screen.enabled, isFalse);
      expect(screen.description, isNull);
      expect(screen.channels, hasLength(1));
      expect(screen.channels.single.channelId, '42');
      expect(screen.channels.single.description, 'General chat');
      expect(screen.channels.single.emoji, isNull);
    });
  });

  group('WelcomeScreenApi', () {
    test('get fetches and deserializes a space welcome screen', () async {
      final log = <CapturedRequest>[];
      final api = WelcomeScreenApi(
        mockRest(
          log: log,
          responder: (_) => jsonData({
            'enabled': true,
            'description': 'Read the rules first',
            'channels': [
              {'channel_id': 'c1', 'description': 'Say hi', 'emoji': '🎉'},
            ],
          }),
        ),
      );

      final result = await api.get('space-1');

      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/spaces/space-1/welcome-screen');
      final screen = result.data as AccordWelcomeScreen;
      expect(screen.enabled, isTrue);
      expect(screen.description, 'Read the rules first');
      expect(screen.channels.single.emoji, '🎉');
    });

    test('encodes qualified space IDs in route paths', () async {
      final log = <CapturedRequest>[];
      final api = WelcomeScreenApi(
        mockRest(
          log: log,
          responder: (_) => jsonData({'enabled': false, 'channels': []}),
        ),
      );

      await api.get('42@remote.example');

      expect(
        log.single.url.path,
        '/api/v1/spaces/42%40remote.example/welcome-screen',
      );
    });

    test('update patches welcome screen payload and returns updated model',
        () async {
      final log = <CapturedRequest>[];
      final api = WelcomeScreenApi(
        mockRest(
          log: log,
          responder: (_) => jsonData({
            'enabled': true,
            'description': 'Updated',
            'channels': [
              {'channel_id': 'c2', 'description': 'Help desk', 'emoji': '❓'},
            ],
          }),
        ),
      );

      final result = await api.update(
        'space-1',
        const AccordWelcomeScreen(
          enabled: true,
          description: 'Updated',
          channels: [
            AccordWelcomeChannel(
              channelId: 'c2',
              description: 'Help desk',
              emoji: '❓',
            ),
          ],
        ),
      );

      expect(result.ok, isTrue);
      expect(log.single.method, 'PATCH');
      expect(log.single.url.path, '/api/v1/spaces/space-1/welcome-screen');
      expect(log.single.jsonBody, {
        'enabled': true,
        'description': 'Updated',
        'channels': [
          {'channel_id': 'c2', 'description': 'Help desk', 'emoji': '❓'},
        ],
      });
      final updated = result.data as AccordWelcomeScreen;
      expect(updated.enabled, isTrue);
      expect(updated.channels.single.channelId, 'c2');
    });

    test('surfaces REST errors without throwing', () async {
      final log = <CapturedRequest>[];
      final api = WelcomeScreenApi(
        mockRest(
          log: log,
          responder: (_) =>
              jsonError('FORBIDDEN', 'Missing manage_space', status: 403),
        ),
      );

      final result = await api.update('space-1', const AccordWelcomeScreen());

      expect(result.ok, isFalse);
      expect(result.statusCode, 403);
      expect(result.error?.message, 'Missing manage_space');
    });

    test('AccordClient exposes welcomeScreen endpoint', () {
      final client = AccordClient(token: 't', baseUrl: 'https://example.test');
      addTearDown(client.dispose);
      expect(client.welcomeScreen, isA<WelcomeScreenApi>());
    });
  });
}
