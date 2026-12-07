import 'package:accordkit/accordkit.dart';

/// Channel types members join by voice: voice channels and stages.
bool isVoiceChannelType(String? type) => type == 'voice' || type == 'stage';

/// Why an audience member can't speak on a stage.
const stageAudienceReason =
    "You're in the audience. Raise your hand to ask to speak.";

/// Whether [state] currently has a raised hand in a stage audience.
bool hasRaisedHand(AccordVoiceState? state) =>
    state?.requestToSpeakTimestamp?.isNotEmpty ?? false;

/// A stage's speakers: everyone who has been brought up.
List<AccordVoiceState> stageSpeakers(Iterable<AccordVoiceState> states) => [
  for (final s in states)
    if (!s.suppress) s,
];

int _compareTimestamps(String a, String b) {
  final parsedA = DateTime.tryParse(a);
  final parsedB = DateTime.tryParse(b);
  if (parsedA != null && parsedB != null) {
    return parsedA.compareTo(parsedB);
  }
  return a.compareTo(b);
}

/// A stage's audience: raised hands first, longest-waiting first, then
/// everyone else in the order given.
List<AccordVoiceState> stageAudience(Iterable<AccordVoiceState> states) {
  final audience = [
    for (final s in states)
      if (s.suppress) s,
  ];
  final raised =
      [
        for (final s in audience)
          if (hasRaisedHand(s)) s,
      ]..sort(
        (a, b) => _compareTimestamps(
          a.requestToSpeakTimestamp!,
          b.requestToSpeakTimestamp!,
        ),
      );
  return [
    ...raised,
    for (final s in audience)
      if (!hasRaisedHand(s)) s,
  ];
}

/// What the current user's stage button does, from their voice state.
enum StageAction {
  /// In the audience: raise a hand.
  raiseHand,

  /// In the audience with a raised hand: lower it.
  lowerHand,

  /// A stage moderator in the audience: step up without asking.
  speak,

  /// A speaker: go back to the audience.
  leaveStage,
}

/// Resolves the stage control action for the current user's [me] voice state.
///
/// Returns null when the user is in the audience, is not a moderator, has not
/// raised their hand, and lacks channel `speak` permission
/// ([canRequestToSpeak] is false).
StageAction? stageActionFor(
  AccordVoiceState? me, {
  required bool moderator,
  bool canRequestToSpeak = true,
}) {
  if (me != null && !me.suppress) return StageAction.leaveStage;
  if (moderator) return StageAction.speak;
  if (hasRaisedHand(me)) return StageAction.lowerHand;
  if (!canRequestToSpeak) return null;
  return StageAction.raiseHand;
}

/// The stage update request body for [action] (see `VoiceApi.updateStage`).
({bool? suppress, bool? requestToSpeak}) stageUpdateFor(StageAction action) =>
    switch (action) {
      StageAction.raiseHand => (suppress: null, requestToSpeak: true),
      StageAction.lowerHand => (suppress: null, requestToSpeak: false),
      StageAction.speak => (suppress: false, requestToSpeak: null),
      StageAction.leaveStage => (suppress: true, requestToSpeak: null),
    };
