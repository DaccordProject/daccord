import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Thin wrapper so each case reads as the decision under test, defaulting the
  // "enabled & audible" knobs that most cases share.
  String? decide({
    bool isMention = false,
    bool isVisibleChannel = false,
    bool isMemberJoin = false,
    bool focused = true,
    bool enabled = true,
    double volume = 1.0,
  }) => SoundManager.soundForMessage(
    isMention: isMention,
    isVisibleChannel: isVisibleChannel,
    isMemberJoin: isMemberJoin,
    focused: focused,
    enabled: enabled,
    volume: volume,
  );

  group('SoundManager.soundForMessage', () {
    test('a member join plays member_join', () {
      expect(decide(isMemberJoin: true), 'member_join');
    });

    test('member join plays even in the visible channel', () {
      expect(decide(isMemberJoin: true, isVisibleChannel: true), 'member_join');
    });

    test('the visible channel is silent, even for a mention', () {
      expect(decide(isVisibleChannel: true), isNull);
      expect(decide(isVisibleChannel: true, isMention: true), isNull);
    });

    test('a mention outside the visible channel plays mention_received', () {
      expect(decide(isMention: true), 'mention_received');
    });

    test('a mention chimes even while focused', () {
      expect(decide(isMention: true, focused: true), 'mention_received');
    });

    test('a non-mention while unfocused plays message_received', () {
      expect(decide(isMention: false, focused: false), 'message_received');
    });

    test('a non-mention while focused is silent', () {
      expect(decide(isMention: false, focused: true), isNull);
    });

    group('gating', () {
      test('disabled sounds are silent regardless of the message', () {
        expect(decide(enabled: false, isMention: true), isNull);
        expect(decide(enabled: false, isMemberJoin: true), isNull);
        expect(decide(enabled: false, focused: false), isNull);
      });

      test('zero volume is silent regardless of the message', () {
        expect(decide(volume: 0.0, isMention: true), isNull);
        expect(decide(volume: 0.0, isMemberJoin: true), isNull);
      });

      test('negative volume is treated as muted', () {
        expect(decide(volume: -0.5, isMention: true), isNull);
      });
    });
  });

  group('SoundManager.silent', () {
    test('defaults to true under flutter test', () {
      // The guard that keeps audio plugins — and the path_provider call behind
      // them — out of the test VM (#220). If this ever defaults to false,
      // every chime fired from code under test throws MissingPluginException
      // from an async gap and fails an unrelated test.
      expect(SoundManager.silent, isTrue);
    });

    test(
      'play is a no-op while silent, even when enabled and audible',
      () async {
        soundManager.enabled = true;
        soundManager.volume = 1.0;

        // Reaching a real AudioPlayer here would throw rather than return.
        await expectLater(soundManager.play('message_received'), completes);
        await expectLater(soundManager.preview('message_received'), completes);
        await expectLater(soundManager.startRingtone(), completes);
        await expectLater(soundManager.stopRingtone(), completes);
      },
    );

    test('init is a no-op while silent', () {
      expect(soundManager.init, returnsNormally);
    });
  });

  group('per-sound switches and preview', () {
    test('every userSounds entry resolves to an existing WAV asset', () {
      final seen = <String>{};
      for (final (name, label) in SoundManager.userSounds) {
        expect(seen.add(name), isTrue, reason: 'duplicate sound key: $name');
        expect(label, isNotEmpty, reason: 'empty label for $name');
        final asset = SoundManager.assetForSound(
          name,
          enabled: true,
          volume: 1.0,
        );
        expect(asset, isNotNull, reason: '$name should resolve to an asset');
        expect(
          File('assets/$asset').existsSync(),
          isTrue,
          reason: 'missing bundled asset assets/$asset for $name',
        );
      }
    });

    test('disabledSounds mutes normal play without affecting other sounds', () {
      const disabled = {'message_received', 'stream_start'};
      expect(
        SoundManager.assetForSound(
          'message_received',
          enabled: true,
          volume: 1.0,
          disabledSounds: disabled,
        ),
        isNull,
      );
      expect(
        SoundManager.assetForSound(
          'stream_start',
          enabled: true,
          volume: 1.0,
          disabledSounds: disabled,
        ),
        isNull,
      );
      expect(
        SoundManager.assetForSound(
          'mention_received',
          enabled: true,
          volume: 1.0,
          disabledSounds: disabled,
        ),
        'sfx/mention_received.wav',
      );
      expect(
        SoundManager.assetForSound(
          'stream_stop',
          enabled: true,
          volume: 1.0,
          disabledSounds: disabled,
        ),
        'sfx/stream_stop.wav',
      );
    });

    test('preview bypasses disabledSounds but still obeys master mute/volume', () {
      const disabled = {'mute'};
      expect(
        SoundManager.assetForSound(
          'mute',
          enabled: true,
          volume: 0.8,
          disabledSounds: disabled,
          isPreview: true,
        ),
        'sfx/mute.wav',
      );
      expect(
        SoundManager.assetForSound(
          'mute',
          enabled: false,
          volume: 0.8,
          disabledSounds: disabled,
          isPreview: true,
        ),
        isNull,
      );
      expect(
        SoundManager.assetForSound(
          'mute',
          enabled: true,
          volume: 0.0,
          disabledSounds: disabled,
          isPreview: true,
        ),
        isNull,
      );
    });

    test('assetForRingtone gates incoming and outgoing ringtones independently', () {
      expect(
        SoundManager.assetForRingtone(
          outgoing: false,
          enabled: true,
          volume: 1.0,
          alreadyRinging: false,
          disabledSounds: const {'ringtone'},
        ),
        isNull,
      );
      expect(
        SoundManager.assetForRingtone(
          outgoing: true,
          enabled: true,
          volume: 1.0,
          alreadyRinging: false,
          disabledSounds: const {'ringtone'},
        ),
        'sfx/ring_outgoing.wav',
      );
      expect(
        SoundManager.assetForRingtone(
          outgoing: true,
          enabled: true,
          volume: 1.0,
          alreadyRinging: false,
          disabledSounds: const {'ring_outgoing'},
        ),
        isNull,
      );
      expect(
        SoundManager.assetForRingtone(
          outgoing: false,
          enabled: true,
          volume: 1.0,
          alreadyRinging: true,
        ),
        isNull,
      );
    });
  });

  group('SoundManager during a voice call (#323)', () {
    tearDown(() => soundManager.voiceSessionActive = false);

    test('one-shot chimes are held back only on iOS', () {
      // iOS: audioplayers deactivates the shared AVAudioSession when a one-shot
      // finishes, which kills WebRTC's capture/playback mid-call.
      expect(
        SoundManager.allowsOneShotInCall(
          platform: TargetPlatform.iOS,
          isWeb: false,
        ),
        isFalse,
      );
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(
          SoundManager.allowsOneShotInCall(platform: platform, isWeb: false),
          isTrue,
          reason: '$platform has no shared session to break',
        );
      }
      // A browser on an iPhone reports iOS but plays through the web backend.
      expect(
        SoundManager.allowsOneShotInCall(
          platform: TargetPlatform.iOS,
          isWeb: true,
        ),
        isTrue,
      );
    });

    test(
      'play and the ringtone stay no-ops while silent, in-call too',
      () async {
        soundManager.enabled = true;
        soundManager.volume = 1.0;
        soundManager.voiceSessionActive = true;
        await expectLater(soundManager.play('mute'), completes);
        await expectLater(
          soundManager.startRingtone(outgoing: true),
          completes,
        );
        await expectLater(soundManager.stopRingtone(), completes);
      },
    );

    test('Android context never takes audio focus, leaves globals alone', () {
      final context = SoundManager.audioContextFor(TargetPlatform.android)!;
      expect(context.android.audioFocus, AndroidAudioFocus.none);
      // These two are written straight to AudioManager when applied; keeping
      // the plugin defaults means the startup-time write is a no-op and the
      // call's MODE_IN_COMMUNICATION is never touched.
      expect(context.android.audioMode, AndroidAudioMode.normal);
      expect(context.android.isSpeakerphoneOn, isFalse);
      // Volume/routing semantics unchanged from the plugin default.
      expect(context.android.usageType, AndroidUsageType.media);
    });

    test('iOS context keeps playback but mixes with other audio', () {
      final context = SoundManager.audioContextFor(TargetPlatform.iOS)!;
      expect(context.iOS.category, AVAudioSessionCategory.playback);
      expect(
        context.iOS.options,
        contains(AVAudioSessionOptions.mixWithOthers),
      );
    });

    test('desktop has no audio context to configure', () {
      expect(SoundManager.audioContextFor(TargetPlatform.linux), isNull);
      expect(SoundManager.audioContextFor(TargetPlatform.macOS), isNull);
      expect(SoundManager.audioContextFor(TargetPlatform.windows), isNull);
    });
  });

  group('SoundManager without an audio backend', () {
    // How the audioplayers_linux fork answers `create` when GStreamer can't
    // build a player (no `playbin`). Unforked, that was a C++ throw that
    // aborted the whole app at startup.
    const players = MethodChannel('xyz.luan/audioplayers');
    const channels = [
      players,
      MethodChannel('xyz.luan/audioplayers.global'),
      MethodChannel('xyz.luan/audioplayers.global/events'),
    ];
    final calls = <String>[];

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (channel != players) return 1;
          calls.add(call.method);
          if (call.method == 'create') {
            throw PlatformException(
              code: 'LinuxAudioError',
              message: 'Not all elements could be created.',
            );
          }
          return null;
        });
      }
      SoundManager.silent = false;
    });

    tearDown(() {
      SoundManager.silent = true;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });

    test('a player that cannot be created silences sounds', () async {
      soundManager
        ..enabled = true
        ..volume = 1.0
        ..init();
      await pumpEventQueue();
      expect(calls, contains('create'));

      // Later chimes no-op without errors or further platform calls.
      calls.clear();
      await expectLater(soundManager.play('message_received'), completes);
      await expectLater(soundManager.startRingtone(), completes);
      await expectLater(soundManager.stopRingtone(), completes);
      expect(calls, isEmpty);
    });
  });
}
