import 'dart:io';
import 'package:bonfire/features/e2em/models/e2em_preferences.dart';

import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/voice/utils/afk_logic.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  const server = 'account@https://server.example';
  ServerEntityKey key(String id) => ServerEntityKey(server, id);
  List<String> encoded(Iterable<String> ids) => [
    for (final id in ids) key(id).encoded,
  ];
  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('accord-settings-test');
    Hive.init(tempDir.path);
    await Hive.openBox('accord-settings');
  });

  tearDown(() async {
    await Hive.deleteBoxFromDisk('accord-settings');
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ProviderContainer makeContainer() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  SettingsController controllerOf(ProviderContainer c) =>
      c.read(settingsControllerProvider.notifier);

  AccordSettings stateOf(ProviderContainer c) =>
      c.read(settingsControllerProvider);

  test(
    'E2EM rules persist across rebuilds and backups without runtime secrets',
    () {
      final container = makeContainer();
      final selected = const E2emPreferences(
        enabled: true,
        categories: ['pii.email'],
        customRules: ['Keep launch dates private.'],
        response: E2emResponse.review,
        threshold: 0.5,
      );
      controllerOf(container).setE2em(selected);
      expect(stateOf(makeContainer()).e2em.toJson(), selected.toJson());
      final backup = controllerOf(container).exportJson();
      expect(backup['e2em'], selected.toJson());
      expect(
        controllerOf(container).importJson({
          ...backup,
          'e2em': {'enabled': true, 'response': 'allow'},
        }),
        isFalse,
      );
      expect(stateOf(container).e2em.toJson(), selected.toJson());
    },
  );

  group('addRecentEmoji', () {
    test('adds a new token to the front', () {
      final c = makeContainer();
      controllerOf(c).addRecentEmoji('😀');
      controllerOf(c).addRecentEmoji('🎉');
      expect(stateOf(c).recentEmoji, ['🎉', '😀']);
    });

    test(
      're-adding an existing token moves it to the front without duplicating',
      () {
        final c = makeContainer();
        controllerOf(c)
          ..addRecentEmoji('a')
          ..addRecentEmoji('b')
          ..addRecentEmoji('c')
          ..addRecentEmoji('a');
        expect(stateOf(c).recentEmoji, ['a', 'c', 'b']);
      },
    );

    test('caps the list at 24 — the 25th add drops the oldest', () {
      final c = makeContainer();
      final ctrl = controllerOf(c);
      for (var i = 0; i < 25; i++) {
        ctrl.addRecentEmoji('e$i');
      }
      final recent = stateOf(c).recentEmoji;
      expect(recent.length, 24);
      expect(recent.first, 'e24'); // most-recent at the front
      expect(recent.last, 'e1'); // 'e0' (oldest) dropped
      expect(recent.contains('e0'), isFalse);
    });

    test('an empty token is a no-op and does not persist', () {
      final c = makeContainer();
      controllerOf(c).addRecentEmoji('');
      expect(stateOf(c).recentEmoji, isEmpty);
      // Nothing written to the box.
      expect(Hive.box('accord-settings').get('settings'), isNull);
    });
  });

  group('setEmojiSkinTone', () {
    test('clamps to 0..5 and persists across rebuilds', () {
      final c1 = makeContainer();
      controllerOf(c1).setEmojiSkinTone(-3);
      expect(stateOf(c1).emojiSkinTone, 0);
      controllerOf(c1).setEmojiSkinTone(9);
      expect(stateOf(c1).emojiSkinTone, 5);
      controllerOf(c1).setEmojiSkinTone(2);
      expect(stateOf(c1).emojiSkinTone, 2);

      final c2 = makeContainer();
      expect(stateOf(c2).emojiSkinTone, 2);
    });
  });

  group('setSfxVolume', () {
    test('clamps a value above 1.0 down to 1.0', () {
      final c = makeContainer();
      controllerOf(c).setSfxVolume(2.5);
      expect(stateOf(c).sfxVolume, 1.0);
    });

    test('clamps a value below 0.0 up to 0.0', () {
      final c = makeContainer();
      controllerOf(c).setSfxVolume(-3.0);
      expect(stateOf(c).sfxVolume, 0.0);
    });

    test('leaves an in-range value untouched', () {
      final c = makeContainer();
      controllerOf(c).setSfxVolume(0.6);
      expect(stateOf(c).sfxVolume, 0.6);
    });
  });

  group('per-user volume', () {
    test('defaults to 100 % and unmuted', () {
      final c = makeContainer();
      expect(stateOf(c).userVolume(server, 'u1'), 100);
      expect(stateOf(c).isUserLocallyMuted(server, 'u1'), isFalse);
      expect(stateOf(c).userVolumesFor(server), isEmpty);
    });

    test('stores, clamps and survives a controller rebuild', () {
      final c = makeContainer();
      controllerOf(c)
        ..setUserVolume(server, 'u1', 150)
        ..setUserVolume(server, 'u2', 999)
        ..setUserVolume(server, 'u3', -25);
      final rebuilt = makeContainer();
      expect(stateOf(rebuilt).userVolume(server, 'u1'), 150);
      expect(stateOf(rebuilt).userVolume(server, 'u2'), 200);
      expect(stateOf(rebuilt).userVolume(server, 'u3'), 0);
    });

    test('setting 100 % drops the override', () {
      final c = makeContainer();
      controllerOf(c)
        ..setUserVolume(server, 'u1', 40)
        ..setUserVolume(server, 'u1', 100);
      expect(stateOf(c).userVolumes, isEmpty);
    });

    test('mute for me maps to 0 and unmuting restores the volume', () {
      final c = makeContainer();
      controllerOf(c)
        ..setUserVolume(server, 'u1', 70)
        ..setUserLocallyMuted(server, 'u1', true);
      expect(stateOf(c).userVolumesFor(server), {'u1': 0});
      controllerOf(c).setUserLocallyMuted(server, 'u1', false);
      expect(stateOf(c).userVolumesFor(server), {'u1': 70});
    });

    test('reset restores 100 % and unmutes', () {
      final c = makeContainer();
      controllerOf(c)
        ..setUserVolume(server, 'u1', 30)
        ..setUserLocallyMuted(server, 'u1', true)
        ..resetUserVolume(server, 'u1');
      expect(stateOf(c).userVolume(server, 'u1'), 100);
      expect(stateOf(c).isUserLocallyMuted(server, 'u1'), isFalse);
    });

    test('identical user IDs on two servers keep independent volumes', () {
      const other = 'account@https://other.example';
      final c = makeContainer();
      controllerOf(c)
        ..setUserVolume(server, 'u1', 50)
        ..setUserVolume(other, 'u1', 180);
      expect(stateOf(c).userVolumesFor(server), {'u1': 50});
      expect(stateOf(c).userVolumesFor(other), {'u1': 180});
      expect(stateOf(c).userVolumes.keys, contains(key('u1').encoded));
    });

    test('stream volume is stored and muted apart from voice volume', () {
      final c = makeContainer();
      final streamId = streamVolumeId('u1');
      controllerOf(c)
        ..setUserVolume(server, 'u1', 120)
        ..setUserVolume(server, streamId, 45)
        ..setUserLocallyMuted(server, streamId, true);

      final rebuilt = makeContainer();
      expect(stateOf(rebuilt).userVolume(server, 'u1'), 120);
      expect(stateOf(rebuilt).isUserLocallyMuted(server, 'u1'), isFalse);
      expect(stateOf(rebuilt).userVolume(server, streamId), 45);
      expect(stateOf(rebuilt).isUserLocallyMuted(server, streamId), isTrue);
      expect(stateOf(rebuilt).userVolumesFor(server), {
        'u1': 120,
        streamId: 0,
      });

      controllerOf(rebuilt).setUserLocallyMuted(server, streamId, false);
      expect(stateOf(rebuilt).userVolumesFor(server), {
        'u1': 120,
        streamId: 45,
      });
    });
  });

  group('push to talk', () {
    test('defaults to off on the key left of 1', () {
      final c = makeContainer();
      expect(stateOf(c).pushToTalk, isFalse);
      expect(stateOf(c).pushToTalkKey, AccordSettings.defaultPushToTalkKey);
      expect(
        stateOf(c).pushToTalkKeyLabel,
        AccordSettings.defaultPushToTalkKeyLabel,
      );
    });

    test('binding persists across a controller rebuild', () {
      final c = makeContainer();
      controllerOf(c)
        ..setPushToTalk(true)
        ..setPushToTalkKey(0x00070019, 'V');
      final rebuilt = makeContainer();
      expect(stateOf(rebuilt).pushToTalk, isTrue);
      expect(stateOf(rebuilt).pushToTalkKey, 0x00070019);
      expect(stateOf(rebuilt).pushToTalkKeyLabel, 'V');
    });

    test('blank key label falls back to question mark', () {
      final c = makeContainer();
      controllerOf(c).setPushToTalkKey(0x00070042, '   ');
      expect(stateOf(c).pushToTalkKey, 0x00070042);
      expect(stateOf(c).pushToTalkKeyLabel, '?');
    });
  });

  group('acceptRules', () {
    test('records acceptance and survives a controller rebuild', () {
      final c1 = makeContainer();
      controllerOf(c1).acceptRules(server, 'space-1');
      expect(stateOf(c1).isRulesAccepted(server, 'space-1'), isTrue);
      expect(stateOf(c1).isRulesAccepted(server, 'space-2'), isFalse);

      // The reported bug: the rules popup reappeared every join because
      // acceptance was in-memory. It must now survive a fresh controller.
      final c2 = makeContainer();
      expect(stateOf(c2).isRulesAccepted(server, 'space-1'), isTrue);
    });

    test('re-accepting the same space is a no-op (no duplicates)', () {
      final c = makeContainer();
      controllerOf(c)
        ..acceptRules(server, 's')
        ..acceptRules(server, 's');
      expect(stateOf(c).acceptedRuleSpaces, encoded(['s']));
    });
  });

  group('acknowledgeNsfw', () {
    test('records and persists per-channel acknowledgement', () {
      final c1 = makeContainer();
      controllerOf(c1).acknowledgeNsfw(server, 'chan-1');
      final c2 = makeContainer();
      expect(stateOf(c2).isNsfwAcknowledged(server, 'chan-1'), isTrue);
      expect(stateOf(c2).isNsfwAcknowledged(server, 'chan-2'), isFalse);
    });
  });

  group('setCategoryCollapsed', () {
    test('toggles per-space and persists', () {
      final c1 = makeContainer();
      controllerOf(c1).setCategoryCollapsed(server, 'space', 'cat', true);
      expect(stateOf(c1).isCategoryCollapsed(server, 'space', 'cat'), isTrue);

      final c2 = makeContainer();
      expect(stateOf(c2).isCategoryCollapsed(server, 'space', 'cat'), isTrue);

      controllerOf(c2).setCategoryCollapsed(server, 'space', 'cat', false);
      expect(stateOf(c2).isCategoryCollapsed(server, 'space', 'cat'), isFalse);
      // Cleared spaces drop out of the map entirely.
      expect(
        stateOf(c2).collapsedCategories.containsKey(key('space').encoded),
        isFalse,
      );
    });

    test('collapse state is scoped to its space', () {
      final c = makeContainer();
      controllerOf(c).setCategoryCollapsed(server, 'space-a', 'cat', true);
      expect(stateOf(c).isCategoryCollapsed(server, 'space-b', 'cat'), isFalse);
    });
  });

  group('setDraft', () {
    test('saves, restores across rebuild, and clears on blank', () {
      final c1 = makeContainer();
      controllerOf(c1).setDraft(server, 'chan', 'half-typed message');
      expect(stateOf(c1).draftFor(server, 'chan'), 'half-typed message');

      final c2 = makeContainer();
      expect(stateOf(c2).draftFor(server, 'chan'), 'half-typed message');

      controllerOf(c2).setDraft(server, 'chan', '');
      expect(stateOf(c2).draftFor(server, 'chan'), '');
      expect(stateOf(c2).drafts.containsKey(key('chan').encoded), isFalse);
    });

    test('identical channel IDs on two servers keep independent drafts', () {
      final c = makeContainer();
      controllerOf(c)
        ..setDraft('server-a', 'same-id', 'draft from A')
        ..setDraft('server-b', 'same-id', 'draft from B');

      expect(stateOf(c).draftFor('server-a', 'same-id'), 'draft from A');
      expect(stateOf(c).draftFor('server-b', 'same-id'), 'draft from B');
    });
  });

  group('legacy entity-key migration', () {
    test(
      'the active server claims bare keys without exposing them to another',
      () async {
        await Hive.box('accord-settings').put('settings', {
          'drafts': {'same-id': 'legacy draft'},
          'hiddenSpaces': ['same-id'],
          'spaceOrder': ['same-id'],
          'spaceFolders': [
            {
              'id': 'folder',
              'name': 'Legacy',
              'spaceIds': ['same-id'],
            },
          ],
        });
        final c = makeContainer();

        controllerOf(c).claimLegacyEntityKeys('server-a');

        expect(stateOf(c).draftFor('server-a', 'same-id'), 'legacy draft');
        expect(stateOf(c).draftFor('server-b', 'same-id'), isEmpty);
        expect(stateOf(c).hiddenSpaces, [
          ServerEntityKey('server-a', 'same-id').encoded,
        ]);
        expect(stateOf(c).spaceFolders.single.spaceIds, [
          ServerEntityKey('server-a', 'same-id').encoded,
        ]);

        final restored = makeContainer();
        expect(
          stateOf(restored).draftFor('server-a', 'same-id'),
          'legacy draft',
        );
        expect(stateOf(restored).draftFor('server-b', 'same-id'), isEmpty);
      },
    );
  });

  group('persistence', () {
    test('a setter survives a controller rebuild (re-reading the box)', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..addRecentEmoji('💾')
        ..setSfxVolume(0.3)
        ..setSuppressEveryone(true);

      // A fresh container rebuilds the controller from the Hive box.
      final c2 = makeContainer();
      final restored = stateOf(c2);
      expect(restored.recentEmoji, ['💾']);
      expect(restored.sfxVolume, 0.3);
      expect(restored.suppressEveryone, isTrue);
    });

    test('clamped volume is what gets persisted', () {
      final c1 = makeContainer();
      controllerOf(c1).setSfxVolume(9.0);

      final c2 = makeContainer();
      expect(stateOf(c2).sfxVolume, 1.0);
    });
  });

  group('setConvertEmoticons', () {
    test('defaults to on', () {
      expect(stateOf(makeContainer()).convertEmoticons, isTrue);
    });

    test('turning it off persists across a controller rebuild', () {
      controllerOf(makeContainer()).setConvertEmoticons(false);
      expect(stateOf(makeContainer()).convertEmoticons, isFalse);
    });
  });

  group('accessibility settings', () {
    test('reduced motion, UI scale, and saturation persist across rebuild', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..setReducedMotion(true)
        ..setUiScale(1.3)
        ..setUiSaturation(0.5);

      final restored = stateOf(makeContainer());
      expect(restored.reducedMotion, isTrue);
      expect(restored.uiScale, 1.3);
      expect(restored.uiSaturation, 0.5);
    });

    test('setUiScale and setUiSaturation clamp out-of-range values', () {
      final c = makeContainer();
      controllerOf(c)
        ..setUiScale(9.0)
        ..setUiSaturation(2.5);
      expect(stateOf(c).uiScale, AccordSettings.maxUiScale);
      expect(stateOf(c).uiSaturation, 1.0);

      controllerOf(c)
        ..setUiScale(0.1)
        ..setUiSaturation(-1.0);
      expect(stateOf(c).uiScale, AccordSettings.minUiScale);
      expect(stateOf(c).uiSaturation, 0.0);

      final restored = stateOf(makeContainer());
      expect(restored.uiScale, AccordSettings.minUiScale);
      expect(restored.uiSaturation, 0.0);
    });
  });

  group('setSoundEnabled', () {
    test('disables individual sounds, keeps list sorted, and persists', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..setSoundEnabled('ringtone', false)
        ..setSoundEnabled('message_sent', false)
        ..setSoundEnabled('ringtone', false);

      expect(stateOf(c1).disabledSounds, ['message_sent', 'ringtone']);
      expect(stateOf(c1).isSoundEnabled('ringtone'), isFalse);
      expect(stateOf(c1).isSoundEnabled('message_received'), isTrue);

      final c2 = makeContainer();
      expect(stateOf(c2).disabledSounds, ['message_sent', 'ringtone']);

      controllerOf(c2).setSoundEnabled('ringtone', true);
      expect(stateOf(c2).disabledSounds, ['message_sent']);
      expect(stateOf(c2).isSoundEnabled('ringtone'), isTrue);

      final c3 = makeContainer();
      expect(stateOf(c3).disabledSounds, ['message_sent']);
    });
  });

  group('voice settings', () {
    test('input/output volume clamps to 0–200', () {
      final c = makeContainer();
      controllerOf(c)
        ..setInputVolume(500)
        ..setOutputVolume(-50);
      expect(stateOf(c).inputVolume, 200);
      expect(stateOf(c).outputVolume, 0);
    });

    test('input sensitivity clamps to 0–100', () {
      final c = makeContainer();
      controllerOf(c).setInputSensitivity(250);
      expect(stateOf(c).inputSensitivity, 100);
    });

    test('speakingThreshold maps sensitivity logarithmically', () {
      const s0 = AccordSettings(inputSensitivity: 0);
      const s50 = AccordSettings(inputSensitivity: 50);
      const s100 = AccordSettings(inputSensitivity: 100);
      expect(s0.speakingThreshold, closeTo(0.1, 1e-6));
      expect(s50.speakingThreshold, closeTo(0.00316, 1e-4));
      expect(s100.speakingThreshold, closeTo(0.0001, 1e-6));
      // Higher sensitivity → lower threshold.
      expect(s100.speakingThreshold, lessThan(s0.speakingThreshold));
    });

    test('device + volume selections survive a controller rebuild', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..setAudioInputDevice('mic-1')
        ..setAudioOutputDevice('spk-2')
        ..setVideoInputDevice('cam-3')
        ..setInputVolume(150)
        ..setOutputVolume(80)
        ..setInputSensitivity(70);

      final c2 = makeContainer();
      final s = stateOf(c2);
      expect(s.audioInputDeviceId, 'mic-1');
      expect(s.audioOutputDeviceId, 'spk-2');
      expect(s.videoInputDeviceId, 'cam-3');
      expect(s.inputVolume, 150);
      expect(s.outputVolume, 80);
      expect(s.inputSensitivity, 70);
    });

    test('the AFK timeout is settable and survives a controller rebuild', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..setVoiceAfkTimeoutMinutes(5)
        ..setVoiceAfkAutoMove(false);

      final s = stateOf(makeContainer());
      expect(s.voiceAfkTimeoutMinutes, 5);
      expect(s.voiceAfkAutoMove, isFalse);
    });

    test('setting the AFK timeout to 0 turns detection off', () {
      final c = makeContainer();
      controllerOf(c).setVoiceAfkTimeoutMinutes(0);
      expect(stateOf(c).voiceAfkTimeoutMinutes, 0);
      expect(effectiveAfkTimeout(stateOf(c).voiceAfkTimeoutMinutes), isNull);
    });

    test('a negative AFK timeout clamps to off rather than going negative', () {
      final c = makeContainer();
      controllerOf(c).setVoiceAfkTimeoutMinutes(-30);
      expect(stateOf(c).voiceAfkTimeoutMinutes, 0);
    });
  });

  group('screen-share quality settings', () {
    test('resolution clamps to the available options', () {
      final c = makeContainer();
      controllerOf(c).setScreenShareResolution(99);
      expect(
        stateOf(c).screenShareResolution,
        AccordSettings.screenShareResolutionLabels.length - 1,
      );
      controllerOf(c).setScreenShareResolution(-1);
      expect(stateOf(c).screenShareResolution, 0);
    });

    test('an unsupported frame rate is ignored', () {
      final c = makeContainer();
      controllerOf(c).setScreenShareFps(24);
      expect(stateOf(c).screenShareFps, AccordSettings.defaultScreenShareFps);
      controllerOf(c).setScreenShareFps(15);
      expect(stateOf(c).screenShareFps, 15);
    });

    test('the selection survives a controller rebuild', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..setScreenShareResolution(2)
        ..setScreenShareFps(30)
        ..setScreenShareMotionPriority(false)
        ..setScreenShareAudio(false);

      final s = stateOf(makeContainer());
      expect(s.screenShareResolution, 2);
      expect(s.screenShareFps, 30);
      expect(s.screenShareMotionPriority, isFalse);
      expect(s.screenShareAudio, isFalse);
    });

    test('changing screen-share quality leaves the camera alone', () {
      final c = makeContainer();
      controllerOf(c)
        ..setVideoResolution(2)
        ..setVideoFps(30)
        ..setScreenShareResolution(1)
        ..setScreenShareFps(60);
      final s = stateOf(c);
      expect(s.videoResolution, 2);
      expect(s.videoFps, 30);
      expect(s.videoDimensions, (1920, 1080));
      expect(s.screenShareDimensions, (1280, 720));
      expect(s.screenShareFps, 60);
    });
  });

  group('setSpaceOrder', () {
    test('persists the ordering across a controller rebuild', () {
      final c1 = makeContainer();
      controllerOf(c1).setSpaceOrder([key('s3'), key('s1'), key('s2')]);
      expect(stateOf(c1).spaceOrder, encoded(['s3', 's1', 's2']));

      final c2 = makeContainer();
      expect(stateOf(c2).spaceOrder, encoded(['s3', 's1', 's2']));
    });

    test('overwrites a previous order', () {
      final c = makeContainer();
      controllerOf(c)
        ..setSpaceOrder([key('a'), key('b'), key('c')])
        ..setSpaceOrder([key('c'), key('a')]);
      expect(stateOf(c).spaceOrder, encoded(['c', 'a']));
    });

    test(
      'keeps colliding space IDs from two servers as separate rail entries',
      () {
        final c = makeContainer();
        final onA = ServerEntityKey('server-a', 'same-space');
        final onB = ServerEntityKey('server-b', 'same-space');

        controllerOf(c).setSpaceOrder([onA, onB]);
        controllerOf(c).createFolder(spaces: [onA, onB]);

        expect(stateOf(c).spaceOrder, [onA.encoded, onB.encoded]);
        expect(stateOf(c).spaceFolders.single.spaceIds, [
          onA.encoded,
          onB.encoded,
        ]);
        expect(onA.encoded, isNot(onB.encoded));
      },
    );
  });

  group('createFolder', () {
    test('creates a folder with the given name and space ids', () {
      final c = makeContainer();
      controllerOf(
        c,
      ).createFolder(name: 'work', spaces: [key('s1'), key('s2')]);
      final folders = stateOf(c).spaceFolders;
      expect(folders.length, 1);
      expect(folders.first.name, 'work');
      expect(folders.first.spaceIds, encoded(['s1', 's2']));
    });

    test('returns the id of the newly created folder', () {
      final c = makeContainer();
      final id = controllerOf(c).createFolder(name: 'x');
      expect(stateOf(c).spaceFolders.first.id, id);
    });

    test(
      'removes the given spaces from any existing folder they belong to',
      () {
        final c = makeContainer();
        controllerOf(
          c,
        ).createFolder(name: 'old', spaces: [key('s1'), key('s3')]);
        controllerOf(
          c,
        ).createFolder(name: 'new', spaces: [key('s1'), key('s2')]);
        final folders = stateOf(c).spaceFolders;
        final old = folders.firstWhere((f) => f.name == 'old');
        final newF = folders.firstWhere((f) => f.name == 'new');
        expect(old.spaceIds, [
          key('s3').encoded,
        ], reason: 's1 should have been stripped from old');
        expect(newF.spaceIds, encoded(['s1', 's2']));
      },
    );

    test('merge via drop-onto creates folder with target first then dragged', () {
      // Simulates the onMergeSpace callback: createFolder(spaceIds: [target, dragged])
      final c = makeContainer();
      controllerOf(c).createFolder(spaces: [key('target'), key('dragged')]);
      expect(
        stateOf(c).spaceFolders.first.spaceIds,
        encoded(['target', 'dragged']),
      );
    });

    test('merging a space already in a folder moves it to the new one', () {
      final c = makeContainer();
      controllerOf(
        c,
      ).createFolder(name: 'existing', spaces: [key('s1'), key('s3')]);
      controllerOf(c).createFolder(spaces: [key('s1'), key('s2')]);
      final existing = stateOf(
        c,
      ).spaceFolders.firstWhere((f) => f.name == 'existing');
      expect(
        existing.spaceIds,
        encoded(['s3']),
        reason: 's1 must leave the old folder',
      );
      expect(stateOf(c).spaceFolders.last.spaceIds, encoded(['s1', 's2']));
    });
  });

  group('moveSpaceToFolder', () {
    test('appends a space to the target folder', () {
      final c = makeContainer();
      final fId = controllerOf(c).createFolder(name: 'f', spaces: [key('s1')]);
      controllerOf(c).moveSpaceToFolder(key('s2'), fId);
      expect(stateOf(c).spaceFolders.first.spaceIds, encoded(['s1', 's2']));
    });

    test('inserts before a given member when before is specified', () {
      final c = makeContainer();
      final fId = controllerOf(
        c,
      ).createFolder(name: 'f', spaces: [key('s1'), key('s2')]);
      controllerOf(c).moveSpaceToFolder(key('s3'), fId, before: key('s2'));
      expect(
        stateOf(c).spaceFolders.first.spaceIds,
        encoded(['s1', 's3', 's2']),
      );
    });

    test('removes a space from its folder when folderId is null', () {
      final c = makeContainer();
      controllerOf(c).createFolder(name: 'f', spaces: [key('s1'), key('s2')]);
      controllerOf(c).moveSpaceToFolder(key('s1'), null);
      expect(stateOf(c).spaceFolders.first.spaceIds, encoded(['s2']));
    });

    test('prunes a folder that becomes empty', () {
      final c = makeContainer();
      controllerOf(c).createFolder(name: 'f', spaces: [key('s1')]);
      controllerOf(c).moveSpaceToFolder(key('s1'), null);
      expect(stateOf(c).spaceFolders, isEmpty);
    });

    test('moving across folders leaves the source folder intact', () {
      final c = makeContainer();
      final src = controllerOf(
        c,
      ).createFolder(name: 'src', spaces: [key('s1'), key('s2')]);
      final dst = controllerOf(
        c,
      ).createFolder(name: 'dst', spaces: [key('s3')]);
      controllerOf(c).moveSpaceToFolder(key('s1'), dst);
      expect(stateOf(c).spaceFolders.firstWhere((f) => f.id == src).spaceIds, [
        key('s2').encoded,
      ]);
      expect(stateOf(c).spaceFolders.firstWhere((f) => f.id == dst).spaceIds, [
        key('s3').encoded,
        key('s1').encoded,
      ]);
    });
  });

  group('MCP backup security', () {
    test('enabling MCP generates a nonempty local token', () {
      final c = makeContainer();
      controllerOf(c)
        ..setDeveloperMode(true)
        ..setMcpEnabled(true);

      final settings = stateOf(c);
      expect(settings.mcpEnabled, isTrue);
      expect(settings.mcpToken, matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('export strips the token and disables developer startup flags', () {
      final c = makeContainer();
      final controller = controllerOf(c)
        ..setDeveloperMode(true)
        ..setMcpEnabled(true);

      final exported = controller.exportJson();
      expect(exported, isNot(contains('mcpToken')));
      expect(exported['developerMode'], isFalse);
      expect(exported['mcpEnabled'], isFalse);
    });

    test('fresh-install import cannot enable MCP without a local secret', () {
      final c = makeContainer();
      final imported = controllerOf(c).importJson({
        'themePreset': 'nord',
        'developerMode': true,
        'mcpEnabled': true,
        'mcpAllowedGroups': AccordSettings.mcpToolGroups,
      });

      expect(imported, isTrue);
      expect(stateOf(c).themePreset.name, 'nord');
      expect(stateOf(c).developerMode, isFalse);
      expect(stateOf(c).mcpEnabled, isFalse);
      expect(stateOf(c).mcpToken, isEmpty);

      final restored = stateOf(makeContainer());
      expect(restored.developerMode, isFalse);
      expect(restored.mcpEnabled, isFalse);
      expect(restored.mcpToken, isEmpty);
    });

    test('import preserves a local token but never accepts a backup token', () {
      final c = makeContainer();
      final controller = controllerOf(c)
        ..setDeveloperMode(true)
        ..setMcpEnabled(true);
      final localToken = stateOf(c).mcpToken;

      expect(
        controller.importJson({
          'developerMode': true,
          'mcpEnabled': true,
          'mcpToken': 'attacker-controlled',
        }),
        isTrue,
      );
      expect(stateOf(c).developerMode, isFalse);
      expect(stateOf(c).mcpEnabled, isFalse);
      expect(stateOf(c).mcpToken, localToken);
    });
  });

  group('keybinds persistence', () {
    test('setKeybinds and setDisabledDefaultKeybinds persist across rebuilds', () {
      final c1 = makeContainer();
      const bind = CustomKeybind(
        action: 'toggleMute',
        keyId: 0x6d,
        physicalKey: 0x00070010,
        keyLabel: 'M',
        control: true,
        shift: true,
      );
      controllerOf(c1)
        ..setKeybinds([bind])
        ..setDisabledDefaultKeybinds(['toggleMute', 'toggleMute', 'openSettings']);

      expect(stateOf(c1).keybinds, [bind]);
      expect(stateOf(c1).disabledDefaultKeybinds, ['toggleMute', 'openSettings']);

      final c2 = makeContainer();
      expect(stateOf(c2).keybinds, [bind]);
      expect(stateOf(c2).disabledDefaultKeybinds, ['toggleMute', 'openSettings']);
    });

    test('exportJson and importJson preserve keybinds', () {
      final c1 = makeContainer();
      const bind = CustomKeybind(
        action: 'quickSwitcher',
        keyId: 0x70,
        physicalKey: 0x00070013,
        keyLabel: 'P',
        control: true,
      );
      controllerOf(c1)
        ..setKeybinds([bind])
        ..setDisabledDefaultKeybinds(['quickSwitcher']);
      final backup = controllerOf(c1).exportJson();

      controllerOf(c1)
        ..setKeybinds(const [])
        ..setDisabledDefaultKeybinds(const []);
      expect(controllerOf(c1).importJson(backup), isTrue);
      expect(stateOf(c1).keybinds, [bind]);
      expect(stateOf(c1).disabledDefaultKeybinds, ['quickSwitcher']);
    });
  });

  group('voice audio options persistence', () {
    test('NS/AEC/AGC and high quality audio setters persist across rebuilds', () {
      final c1 = makeContainer();
      controllerOf(c1)
        ..setVoiceNoiseSuppression(false)
        ..setVoiceEchoCancellation(false)
        ..setVoiceAutoGainControl(false)
        ..setVoiceHighQualityAudio(true);

      expect(stateOf(c1).voiceNoiseSuppression, isFalse);
      expect(stateOf(c1).voiceEchoCancellation, isFalse);
      expect(stateOf(c1).voiceAutoGainControl, isFalse);
      expect(stateOf(c1).voiceHighQualityAudio, isTrue);

      final c2 = makeContainer();
      expect(stateOf(c2).voiceNoiseSuppression, isFalse);
      expect(stateOf(c2).voiceEchoCancellation, isFalse);
      expect(stateOf(c2).voiceAutoGainControl, isFalse);
      expect(stateOf(c2).voiceHighQualityAudio, isTrue);
    });
  });
}
