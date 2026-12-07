import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/views/voice_moderation_menu.dart';
import 'package:flutter_test/flutter_test.dart';

AccordVoiceState _vs(String userId, {bool suppress = true, String? hand}) =>
    AccordVoiceState(
      userId: userId,
      suppress: suppress,
      requestToSpeakTimestamp: hand,
    );

void main() {
  test('isVoiceChannelType recognizes voice and stage channels only', () {
    expect(isVoiceChannelType('voice'), isTrue);
    expect(isVoiceChannelType('stage'), isTrue);
    expect(isVoiceChannelType('text'), isFalse);
    expect(isVoiceChannelType('forum'), isFalse);
    expect(isVoiceChannelType(null), isFalse);
  });

  test('hasRaisedHand handles null, empty, and set timestamps', () {
    expect(hasRaisedHand(null), isFalse);
    expect(hasRaisedHand(_vs('u1')), isFalse);
    expect(hasRaisedHand(_vs('u1', hand: '')), isFalse);
    expect(
      hasRaisedHand(_vs('u1', hand: '2026-10-24T10:00:00Z')),
      isTrue,
    );
  });

  test('stageSpeakers and stageAudience split and order raised hands first', () {
    final states = [
      _vs('quiet'),
      _vs('late', hand: '2026-10-24T10:05:00+00:00'),
      _vs('speaker', suppress: false),
      // Same instant as 09:59 UTC (earlier than 10:00Z), testing timezone parsing.
      _vs('earliest-tz', hand: '2026-10-24T11:59:00+02:00'),
      _vs('early', hand: '2026-10-24T10:00:00Z'),
      _vs('also-quiet'),
    ];
    expect(stageSpeakers(states).map((s) => s.userId), ['speaker']);
    expect(stageAudience(states).map((s) => s.userId), [
      'earliest-tz',
      'early',
      'late',
      'quiet',
      'also-quiet',
    ]);
  });

  test('stageActionFor follows audience, raised-hand, moderator, and speaker', () {
    expect(
      stageActionFor(_vs('me'), moderator: false),
      StageAction.raiseHand,
    );
    expect(
      stageActionFor(_vs('me', hand: '2026-10-24T10:00:00Z'), moderator: false),
      StageAction.lowerHand,
    );
    expect(
      stageActionFor(
        _vs('me'),
        moderator: false,
        canRequestToSpeak: false,
      ),
      isNull,
    );
    // An already-raised hand can still be lowered even if speak was later revoked.
    expect(
      stageActionFor(
        _vs('me', hand: '2026-10-24T10:00:00Z'),
        moderator: false,
        canRequestToSpeak: false,
      ),
      StageAction.lowerHand,
    );
    expect(
      stageActionFor(_vs('me'), moderator: true),
      StageAction.speak,
    );
    expect(
      stageActionFor(_vs('me', suppress: false), moderator: false),
      StageAction.leaveStage,
    );
    expect(
      stageActionFor(_vs('me', suppress: false), moderator: true),
      StageAction.leaveStage,
    );
  });

  test('stageUpdateFor builds expected request payloads', () {
    expect(stageUpdateFor(StageAction.raiseHand), (
      suppress: null,
      requestToSpeak: true,
    ));
    expect(stageUpdateFor(StageAction.lowerHand), (
      suppress: null,
      requestToSpeak: false,
    ));
    expect(stageUpdateFor(StageAction.speak), (
      suppress: false,
      requestToSpeak: null,
    ));
    expect(stageUpdateFor(StageAction.leaveStage), (
      suppress: true,
      requestToSpeak: null,
    ));
  });

  test('voiceSpeakBlockedReason distinguishes stage audience from missing perm', () {
    expect(
      voiceSpeakBlockedReason(
        serverMute: false,
        serverDeaf: false,
        suppressed: true,
        stage: true,
      ),
      stageAudienceReason,
    );
    expect(
      voiceSpeakBlockedReason(
        serverMute: false,
        serverDeaf: false,
        suppressed: true,
        stage: false,
      ),
      "You don't have permission to speak in this channel.",
    );
    expect(
      voiceSpeakBlockedReason(
        serverMute: true,
        serverDeaf: false,
        suppressed: true,
        stage: true,
      ),
      'A moderator has muted you.',
    );
    expect(
      voiceSpeakBlockedReason(
        serverMute: false,
        serverDeaf: true,
        suppressed: true,
        stage: true,
      ),
      'A moderator has deafened you.',
    );
  });

  test('voiceMoveTargets includes stage channels alongside voice channels', () {
    final targets = voiceMoveTargets(
      [
        AccordChannel(id: 'c1', type: 'voice', name: 'Lounge'),
        AccordChannel(id: 'c2', type: 'stage', name: 'Town Hall'),
        AccordChannel(id: 'c3', type: 'text', name: 'general'),
        AccordChannel(id: 'c4', type: 'voice', name: 'Games'),
      ],
      'c1',
    );
    expect(targets.map((c) => c.id), ['c2', 'c4']);
  });
}
