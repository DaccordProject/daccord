import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/views/user_volume_menu.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _serverKey = 'self@https://accord.example.test';
const _selfId = 'u-self';
const _otherId = 'u-other';

class _MemorySettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();

  @override
  void setUserVolume(String serverKey, String userId, int volume) {
    final key = ServerEntityKey(serverKey, userId).encoded;
    final clamped = volume.clamp(0, AccordSettings.maxUserVolume);
    final next = Map<String, int>.from(state.userVolumes);
    if (clamped == AccordSettings.defaultUserVolume) {
      if (!next.containsKey(key)) return;
      next.remove(key);
    } else {
      if (next[key] == clamped) return;
      next[key] = clamped;
    }
    state = state.copyWith(userVolumes: next);
  }

  @override
  void setUserLocallyMuted(String serverKey, String userId, bool muted) {
    final key = ServerEntityKey(serverKey, userId).encoded;
    final current = state.locallyMutedUsers;
    if (current.contains(key) == muted) return;
    state = state.copyWith(
      locallyMutedUsers: muted
          ? [...current, key]
          : current.where((k) => k != key).toList(),
    );
  }

  @override
  void resetUserVolume(String serverKey, String userId) {
    setUserVolume(serverKey, userId, AccordSettings.defaultUserVolume);
    setUserLocallyMuted(serverKey, userId, false);
  }
}

class _StubSession extends VoiceSession {
  @override
  Future<void> dispose() async {}
}

class _ConnectedVoiceController extends VoiceController {
  _ConnectedVoiceController(this._connection, VoiceSession session) {
    debugSession = session;
  }
  final VoiceConnection _connection;

  @override
  VoiceConnection build() => _connection;
}

class _FakeVoiceStates extends VoiceStatesController {
  _FakeVoiceStates(this._states);
  final Map<String, Map<String, AccordVoiceState>> _states;

  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => _states;
}

class _FakeUsers extends AccordUsersController {
  _FakeUsers(this._users);
  final Map<String, AccordUser> _users;

  @override
  Map<String, AccordUser> build(String serverKey) => _users;

  @override
  void ensure(String userId) {}
}

class _FakeMembers extends AccordMembersController {
  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      const {};
}

class _ActiveConnections extends ConnectionsController {
  @override
  ConnectionsState build() => const ConnectionsState(activeKey: _serverKey);
}

void main() {
  tearDown(() => debugMaxRemoteVolumePercent = null);

  Widget wrapPanel(Widget child) => ProviderScope(
    overrides: [
      settingsControllerProvider.overrideWith(_MemorySettingsController.new),
    ],
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(body: child),
    ),
  );

  group('UserVolumePanel', () {
    testWidgets('adjusts, mutes, unmutes, and resets per-participant volume', (
      tester,
    ) async {
      debugMaxRemoteVolumePercent = 200;
      await tester.pumpWidget(
        wrapPanel(
          const UserVolumePanel(
            serverKey: _serverKey,
            userId: _otherId,
            name: 'Alice',
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('User Volume'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Mute for me'), findsOneWidget);

      final sliderFinder = find.byKey(const Key('user-volume-slider'));
      final resetFinder = find.byKey(const Key('user-volume-reset'));
      expect(tester.widget<Slider>(sliderFinder).max, 200.0);
      expect(tester.widget<TextButton>(resetFinder).onPressed, isNull);

      // Update volume via Slider callback.
      tester.widget<Slider>(sliderFinder).onChanged!(145.0);
      await tester.pump();
      expect(find.text('145%'), findsOneWidget);
      expect(tester.widget<TextButton>(resetFinder).onPressed, isNotNull);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(UserVolumePanel)),
      );
      expect(
        container
            .read(settingsControllerProvider)
            .userVolume(_serverKey, _otherId),
        145,
      );

      // Mute for me disables the slider and shows Muted.
      await tester.tap(find.byKey(const Key('user-mute-checkbox')));
      await tester.pump();
      expect(find.text('Muted'), findsOneWidget);
      expect(tester.widget<Slider>(sliderFinder).onChanged, isNull);

      // Unmuting restores the chosen volume.
      await tester.tap(find.byKey(const Key('user-mute-checkbox')));
      await tester.pump();
      expect(find.text('145%'), findsOneWidget);
      expect(tester.widget<Slider>(sliderFinder).onChanged, isNotNull);

      // Reset restores 100% and disables itself.
      await tester.tap(resetFinder);
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);
      expect(tester.widget<TextButton>(resetFinder).onPressed, isNull);
    });

    testWidgets('stream mode edits stream volume apart from voice volume', (
      tester,
    ) async {
      debugMaxRemoteVolumePercent = 200;
      await tester.pumpWidget(
        wrapPanel(
          const UserVolumePanel(
            serverKey: _serverKey,
            userId: _otherId,
            name: 'Alice',
            stream: true,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Stream Volume'), findsOneWidget);
      expect(find.text('Mute stream'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(UserVolumePanel)),
      );
      container
          .read(settingsControllerProvider.notifier)
          .setUserVolume(_serverKey, _otherId, 130);
      await tester.pump();

      final sliderFinder = find.byKey(const Key('stream-volume-slider'));
      expect(tester.widget<Slider>(sliderFinder).value, 100.0);

      tester.widget<Slider>(sliderFinder).onChanged!(40.0);
      await tester.pump();
      expect(find.text('40%'), findsOneWidget);

      final settings = container.read(settingsControllerProvider);
      expect(settings.userVolume(_serverKey, _otherId), 130);
      expect(settings.userVolume(_serverKey, streamVolumeId(_otherId)), 40);

      await tester.tap(find.byKey(const Key('stream-mute-checkbox')));
      await tester.pump();
      final mutedSettings = container.read(settingsControllerProvider);
      expect(mutedSettings.isUserLocallyMuted(_serverKey, _otherId), isFalse);
      expect(
        mutedSettings.isUserLocallyMuted(_serverKey, streamVolumeId(_otherId)),
        isTrue,
      );
    });

    testWidgets('clamps slider max and stored values to 100% on web', (
      tester,
    ) async {
      debugMaxRemoteVolumePercent = 100;
      await tester.pumpWidget(
        wrapPanel(
          const UserVolumePanel(
            serverKey: _serverKey,
            userId: _otherId,
            name: 'Alice',
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(UserVolumePanel)),
      );
      // Simulate a 160% setting imported from a native client.
      container
          .read(settingsControllerProvider.notifier)
          .setUserVolume(_serverKey, _otherId, 160);
      await tester.pump();

      final slider = tester.widget<Slider>(
        find.byKey(const Key('user-volume-slider')),
      );
      expect(slider.max, 100.0);
      expect(slider.value, 100.0);
      expect(find.text('100%'), findsOneWidget);
    });
  });

  group('showUserVolumeMenu presentation', () {
    testWidgets('opens a bottom sheet when globalPosition is null (long-press)', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapPanel(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showUserVolumeMenu(
                context,
                serverKey: _serverKey,
                userId: _otherId,
                name: 'Alice',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(UserVolumePanel), findsOneWidget);
    });

    testWidgets(
      'opens an anchored popup menu on desktop layout with globalPosition',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapPanel(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showUserVolumeMenu(
                  context,
                  serverKey: _serverKey,
                  userId: _otherId,
                  name: 'Alice',
                  globalPosition: const Offset(200, 200),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(UserVolumePanel), findsOneWidget);
      },
    );
  });

  group('VoiceChannelView stream volume button', () {
    testWidgets(
      'shows touch-friendly Volume button on remote screen shares and opens Stream Volume',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final server = AccordServer.fromBaseUrl('https://accord.example.test');
        final client = AccordClient(
          token: 'test-token',
          tokenType: 'Bearer',
          baseUrl: server.baseUrl,
          gatewayUrl: server.gatewayUrl,
          cdnUrl: server.cdnUrl,
        );
        addTearDown(client.dispose);

        final session = _StubSession();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsControllerProvider.overrideWith(
                _MemorySettingsController.new,
              ),
              accordAuthProvider.overrideWithValue(
                AccordAuthLoggedIn(
                  client: client,
                  session: AccordSession(
                    server: server,
                    token: 'test-token',
                    userId: _selfId,
                    username: 'me',
                  ),
                ),
              ),
              connectionsControllerProvider.overrideWith(
                _ActiveConnections.new,
              ),
              voiceControllerProvider.overrideWith(
                () => _ConnectedVoiceController(
                  const VoiceConnection(
                    channelId: 'c1',
                    spaceId: 's1',
                    serverKey: _serverKey,
                  ),
                  session,
                ),
              ),
              voiceStatesControllerProvider(_serverKey).overrideWith(
                () => _FakeVoiceStates({
                  'c1': {
                    _otherId: AccordVoiceState(
                      userId: _otherId,
                      channelId: 'c1',
                      selfStream: true,
                    ),
                    _selfId: AccordVoiceState(
                      userId: _selfId,
                      channelId: 'c1',
                      selfStream: true,
                    ),
                  },
                }),
              ),
              accordUsersControllerProvider(_serverKey).overrideWith(
                () => _FakeUsers({
                  _otherId: AccordUser(
                    id: _otherId,
                    username: 'alice',
                    displayName: 'Alice',
                  ),
                  _selfId: AccordUser(
                    id: _selfId,
                    username: 'me',
                    displayName: 'Me',
                  ),
                }),
              ),
              accordMembersControllerProvider(
                _serverKey,
                's1',
              ).overrideWith(_FakeMembers.new),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(
                body: VoiceChannelView(
                  channelId: 'c1',
                  spaceId: 's1',
                  channelName: 'General',
                ),
              ),
            ),
          ),
        );

        await tester.pump();

        expect(
          find.byKey(const Key('stream-volume-$_otherId')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('stream-volume-$_selfId')), findsNothing);

        await tester.tap(find.byKey(const Key('stream-volume-$_otherId')));
        await tester.pumpAndSettle();

        expect(find.text('Stream Volume'), findsOneWidget);
        expect(find.text('Mute stream'), findsOneWidget);
      },
    );
  });
}
