import '../utils/json_utils.dart';

/// One answer of an [AccordPoll].
class AccordPollAnswer {
  AccordPollAnswer({
    required this.answerId,
    required this.text,
    this.emoji,
    this.votes = 0,
    this.me,
  });

  final int answerId;
  final String text;
  final String? emoji;
  int votes;

  /// Whether the signed-in user picked this answer; `null` when the payload
  /// omitted per-viewer state (gateway `message.update` broadcasts carry counts
  /// only).
  bool? me;

  factory AccordPollAnswer.fromJson(Map<String, dynamic> d) => AccordPollAnswer(
        answerId: asInt(d['answer_id']),
        text: asString(d['text']),
        emoji: asStringOrNull(d['emoji']),
        votes: asInt(d['votes']),
        me: d['me'] is bool ? d['me'] as bool : null,
      );

  Map<String, dynamic> toJson() => {
        'answer_id': answerId,
        'text': text,
        if (emoji != null) 'emoji': emoji,
        'votes': votes,
        if (me != null) 'me': me,
      };
}

/// A poll attached to a message (`poll` in message JSON).
class AccordPoll {
  AccordPoll({
    required this.question,
    required this.answers,
    this.allowMultiselect = false,
    this.expiresAt,
    this.closed = false,
    this.totalVotes = 0,
  });

  final String question;
  final List<AccordPollAnswer> answers;
  final bool allowMultiselect;
  final String? expiresAt;
  bool closed;
  int totalVotes;

  /// Whether this copy says which answers the signed-in user picked.
  bool get knowsMine => answers.any((a) => a.me != null);

  /// Whether the signed-in user has voted (as far as this copy knows).
  bool get hasMyVote => answers.any((a) => a.me == true);

  /// Parsed UTC expiry instant, or `null` when [expiresAt] is absent or
  /// malformed. Bare timestamps without a zone suffix are interpreted as UTC.
  DateTime? get expiresAtUtc {
    final raw = expiresAt?.trim();
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    if (parsed.isUtc) return parsed;
    return DateTime.tryParse('${raw}Z') ?? parsed.toUtc();
  }

  /// Whether this poll is closed at [now], either explicitly via [closed] or
  /// because [expiresAtUtc] is no longer in the future.
  bool isClosedAt(DateTime now) {
    if (closed) return true;
    final expires = expiresAtUtc;
    return expires != null && !expires.isAfter(now);
  }

  /// When a gateway broadcast carries counts only, keep the user's own picks
  /// from [previous].
  void adoptMineFrom(AccordPoll previous) {
    if (knowsMine) return;
    final previousById = <int, bool?>{
      for (final old in previous.answers) old.answerId: old.me,
    };
    for (final answer in answers) {
      if (previousById.containsKey(answer.answerId)) {
        answer.me = previousById[answer.answerId];
      }
    }
  }

  factory AccordPoll.fromJson(Map<String, dynamic> d) => AccordPoll(
        question: asString(d['question']),
        answers: [
          for (final a in asList(d['answers']) ?? const [])
            if (asMap(a) != null) AccordPollAnswer.fromJson(asMap(a)!),
        ],
        allowMultiselect: asBool(d['allow_multiselect']),
        expiresAt: asStringOrNull(d['expires_at']),
        closed: asBool(d['closed']),
        totalVotes: asInt(d['total_votes']),
      );

  Map<String, dynamic> toJson() => {
        'question': question,
        'answers': [for (final a in answers) a.toJson()],
        'allow_multiselect': allowMultiselect,
        if (expiresAt != null) 'expires_at': expiresAt,
        'closed': closed,
        'total_votes': totalVotes,
      };
}
