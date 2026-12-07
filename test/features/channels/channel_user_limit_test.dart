import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/views/channel_management.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/views/voice_lobby.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Channels extends AccordChannelsController {
  _Channels(this.channels);
  final List<AccordChannel> channels;
  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => channels;
}

class _ActiveConnections extends ConnectionsController {
  @override
  ConnectionsState build() => const ConnectionsState(activeKey: '');
}

class _IdleVoice extends VoiceController {
  @override
  VoiceConnection build() => const VoiceConnection();
}

class _FakeVoiceStates extends VoiceStatesController {
  _FakeVoiceStates(this.states);
  final Map<String, Map<String, AccordVoiceState>> states;
  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => states;
}

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

void main() {
  group('voice channel user limit editor', () {
    ({Widget widget, List<http.Request> requests}) dialogHost({
      required VoidCallback Function(BuildContext) openDialog,
      List<AccordChannel> channels = const [],
    }) {
      final requests = <http.Request>[];
      final server = AccordServer.fromBaseUrl('https://accord.example.test');
      final client = AccordClient(
        token: 'test-token',
        tokenType: 'Bearer',
        baseUrl: server.baseUrl,
        gatewayUrl: server.gatewayUrl,
        httpClient: MockClient((request) async {
          requests.add(request);
          final body = request.body.isEmpty
              ? <String, dynamic>{}
              : jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 'v1',
              'space_id': 's1',
              'type': body['type'] ?? 'voice',
              'name': body['name'] ?? 'Lounge',
              if (body.containsKey('user_limit'))
                'user_limit': body['user_limit'],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final loggedIn = AccordAuthLoggedIn(
        client: client,
        session: AccordSession(
          server: server,
          token: 'test-token',
          userId: 'u-self',
          username: 'self',
        ),
      );
      final widget = ProviderScope(
        overrides: [
          accordAuthProvider.overrideWithValue(loggedIn),
          connectionsControllerProvider.overrideWith(_ActiveConnections.new),
          accordChannelsControllerProvider('', 's1').overrideWith(
            () => _Channels(channels),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: openDialog(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      return (widget: widget, requests: requests);
    }

    testWidgets('edits, validates, and clears user_limit on a voice channel', (
      tester,
    ) async {
      final voiceChannel = AccordChannel(
        id: 'v1',
        type: 'voice',
        name: 'Lounge',
        userLimit: 10,
      );
      final h = dialogHost(
        channels: [voiceChannel],
        openDialog: (ctx) => () =>
            showEditChannelDialog(ctx, spaceId: 's1', channel: voiceChannel),
      );
      await tester.pumpWidget(h.widget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final limitField = find.byKey(const Key('channel-user-limit-input'));
      expect(limitField, findsOneWidget);
      expect(find.text('10 users'), findsOneWidget);

      // Value above maxUserLimit is rejected inline without sending PATCH.
      await tester.ensureVisible(limitField);
      await tester.enterText(limitField, '120');
      await tester.pump();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(
        find.text('User limit must be between 0 and 99'),
        findsOneWidget,
      );
      expect(h.requests, isEmpty);

      // Valid limit updates user_limit.
      await tester.ensureVisible(limitField);
      await tester.enterText(limitField, '6');
      await tester.pump();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(h.requests.last.method, 'PATCH');
      expect(h.requests.last.url.path, endsWith('/channels/v1'));
      expect(jsonDecode(h.requests.last.body)['user_limit'], 6);

      // Clearing the field sends user_limit: 0 (unlimited).
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(limitField);
      await tester.enterText(limitField, '');
      await tester.pump();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(jsonDecode(h.requests.last.body)['user_limit'], 0);
    });

    testWidgets('hides user_limit field when editing a text channel', (
      tester,
    ) async {
      final textChannel = AccordChannel(
        id: 't1',
        type: 'text',
        name: 'general',
      );
      final h = dialogHost(
        channels: [textChannel],
        openDialog: (ctx) => () =>
            showEditChannelDialog(ctx, spaceId: 's1', channel: textChannel),
      );
      await tester.pumpWidget(h.widget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('channel-user-limit-input')),
        findsNothing,
      );
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final body = jsonDecode(h.requests.last.body) as Map<String, dynamic>;
      expect(body.containsKey('user_limit'), isFalse);
    });
  });

  group('voice lobby user limit indicator', () {
    Widget lobbyHost({
      required AccordChannel channel,
      required Map<String, AccordVoiceState> participants,
    }) => ProviderScope(
      overrides: [
        accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
        connectionsControllerProvider.overrideWith(_ActiveConnections.new),
        settingsControllerProvider.overrideWith(_FakeSettings.new),
        voiceControllerProvider.overrideWith(_IdleVoice.new),
        accordChannelsControllerProvider('', 's1').overrideWith(
          () => _Channels([channel]),
        ),
        voiceStatesControllerProvider('').overrideWith(
          () => _FakeVoiceStates({channel.id: participants}),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(
          body: VoiceLobbyBody(
            channelId: channel.id,
            spaceId: 's1',
            channelName: channel.name,
          ),
        ),
      ),
    );

    testWidgets('shows occupancy pill for capped voice channel and full badge', (
      tester,
    ) async {
      final channel = AccordChannel(
        id: 'c1',
        type: 'voice',
        name: 'Squad',
        userLimit: 2,
      );
      await tester.pumpWidget(
        lobbyHost(
          channel: channel,
          participants: {
            'u1': AccordVoiceState(userId: 'u1', channelId: 'c1'),
          },
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('voice-lobby-occupancy')), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(VoiceLobbyBody)),
      );
      container
          .read(voiceStatesControllerProvider('').notifier)
          .upsert(AccordVoiceState(userId: 'u2', channelId: 'c1'));
      await tester.pump();
      expect(find.text('2/2 • Full'), findsOneWidget);
    });
  });
}
