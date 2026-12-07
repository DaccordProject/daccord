import '../utils/json_utils.dart';
import '../utils/qualified_id.dart';
import 'attachment.dart';
import 'command.dart';
import 'component.dart';
import 'embed.dart';
import 'poll.dart';
import 'reaction.dart';
import 'sticker.dart';

/// A message in a channel, thread, or DM.
class AccordMessage {
  /// Original authenticated ciphertext for serialization; cleartext stays in memory.
  Map<String, dynamic>? encryptedWire;
  Map<String, dynamic>? privatePayload;
  String? encryptionError;

  /// Any `daccord-e2ee:<version>:` envelope (v1, v2, or a newer version this
  /// client cannot read) is ciphertext and never shown as plain text.
  bool get isEncrypted =>
      encryptedWire != null || content.startsWith('daccord-e2ee:');
  String id;
  String channelId;
  String? spaceId;
  String authorId;
  String content;
  String type;
  String timestamp;
  Object? editedAt;
  bool tts;
  bool pinned;
  bool mentionEveryone;
  List<String> mentions;
  List<String> mentionRoles;
  List<AccordAttachment> attachments;
  List<AccordEmbed> embeds;
  List<AccordReaction>? reactions;
  String? replyTo;
  int flags;
  Object? components;

  /// The command or component interaction this bot message answers, if any.
  AccordMessageInteraction? interaction;
  List<String>? stickerIds;

  /// Super reactions (`super_reactions`), counted apart from [reactions].
  List<AccordSuperReaction> superReactions;

  /// The sticker(s) the message carries (`stickers`).
  List<AccordSticker> stickers;
  String? webhookId;

  /// The display name a webhook call chose for this message only
  /// (`webhook_author.name`).
  String? webhookAuthorName;

  /// Optional per-message avatar path/URL supplied by a webhook
  /// (`webhook_author.avatar` or `webhook_author.avatar_url`).
  String? webhookAuthorAvatar;
  String? threadId;
  int replyCount;
  Object? lastReplyAt;
  List<String> threadParticipants;
  Object? title;

  /// The poll attached to this message, if any.
  AccordPoll? poll;

  /// Home domain for a remote-homed (federated) message, or `null` when the
  /// message is homed on the connected server. Falls back to the domain of a
  /// qualified [authorId]. See [isRemote].
  String? origin;

  AccordMessage({
    this.id = '',
    this.channelId = '',
    this.spaceId,
    this.authorId = '',
    this.content = '',
    this.type = 'default',
    this.timestamp = '',
    this.editedAt,
    this.tts = false,
    this.pinned = false,
    this.mentionEveryone = false,
    List<String>? mentions,
    List<String>? mentionRoles,
    List<AccordAttachment>? attachments,
    List<AccordEmbed>? embeds,
    this.reactions,
    this.replyTo,
    this.flags = 0,
    this.components,
    this.interaction,
    this.stickerIds,
    List<AccordSuperReaction>? superReactions,
    List<AccordSticker>? stickers,
    this.webhookId,
    this.webhookAuthorName,
    this.webhookAuthorAvatar,
    this.threadId,
    this.replyCount = 0,
    this.lastReplyAt,
    List<String>? threadParticipants,
    this.title,
    this.poll,
    this.origin,
  })  : mentions = mentions ?? [],
        mentionRoles = mentionRoles ?? [],
        attachments = attachments ?? [],
        embeds = embeds ?? [],
        superReactions = superReactions ?? [],
        stickers = stickers ?? [],
        threadParticipants = threadParticipants ?? [];

  factory AccordMessage.fromJson(Map<String, dynamic> d) {
    final rawWebhookAuthor = asMap(d['webhook_author']);
    final m = AccordMessage(
      id: asString(d['id']),
      channelId: asString(d['channel_id']),
      spaceId: asStringOrNull(d['space_id'] ?? d['guild_id']),
      content: asString(d['content']),
      type: asString(d['type'], 'default'),
      timestamp: asString(d['timestamp'] ?? d['created_at']),
      editedAt: d['edited_at'] ?? d['edited_timestamp'],
      tts: asBool(d['tts']),
      pinned: asBool(d['pinned']),
      mentionEveryone: asBool(d['mention_everyone']),
      flags: asInt(d['flags']),
      components: d['components'],
      interaction: asMap(d['interaction']) == null
          ? null
          : AccordMessageInteraction.fromJson(asMap(d['interaction'])!),
      webhookId: asStringOrNull(d['webhook_id']),
      webhookAuthorName: asStringOrNull(rawWebhookAuthor?['name']),
      webhookAuthorAvatar: asStringOrNull(
        rawWebhookAuthor?['avatar'] ?? rawWebhookAuthor?['avatar_url'],
      ),
      threadId: asStringOrNull(d['thread_id']),
      replyCount: asInt(d['reply_count']),
      lastReplyAt: d['last_reply_at'],
      title: d['title'],
    );

    final rawAuthor = asMap(d['author']);
    m.authorId = rawAuthor != null
        ? asString(rawAuthor['id'])
        : asString(d['author_id']);

    // A remote-homed message carries `origin`; otherwise infer it from a
    // qualified author id or the author's own origin so the UI can flag it.
    m.origin = asStringOrNull(d['origin']) ??
        asStringOrNull(rawAuthor?['origin']) ??
        domainOf(m.authorId);

    for (final u in asList(d['mentions']) ?? const []) {
      final um = asMap(u);
      if (um != null) {
        m.mentions.add(asString(um['id']));
      } else if (u is String) {
        m.mentions.add(u);
      }
    }

    for (final r in asList(d['mention_roles']) ?? const []) {
      m.mentionRoles.add(asString(r));
    }

    for (final a in asList(d['attachments']) ?? const []) {
      final am = asMap(a);
      if (am != null) m.attachments.add(AccordAttachment.fromJson(am));
    }

    for (final e in asList(d['embeds']) ?? const []) {
      final em = asMap(e);
      if (em != null) m.embeds.add(AccordEmbed.fromJson(em));
    }

    final rawReactions = asList(d['reactions']);
    if (rawReactions != null) {
      m.reactions = [
        for (final r in rawReactions)
          if (asMap(r) != null) AccordReaction.fromJson(asMap(r)!),
      ];
    }

    for (final r in asList(d['super_reactions']) ?? const []) {
      final rm = asMap(r);
      if (rm != null) m.superReactions.add(AccordSuperReaction.fromJson(rm));
    }

    final rawRef = d['reply_to'] ?? d['message_reference'];
    final refMap = asMap(rawRef);
    if (refMap != null) {
      m.replyTo = asStringOrNull(refMap['message_id']);
    } else if (rawRef is String) {
      m.replyTo = rawRef;
    }

    for (final s in asList(d['stickers']) ?? const []) {
      final sm = asMap(s);
      if (sm != null) m.stickers.add(AccordSticker.fromJson(sm));
    }

    final rawStickers = asList(d['sticker_ids'] ?? d['sticker_items']);
    if (rawStickers != null) {
      m.stickerIds = [
        for (final s in rawStickers)
          asMap(s) != null ? asString(asMap(s)!['id']) : asString(s),
      ];
    }

    for (final p in asList(d['thread_participants']) ?? const []) {
      m.threadParticipants.add(asString(p));
    }

    final rawPoll = asMap(d['poll']);
    if (rawPoll != null) m.poll = AccordPoll.fromJson(rawPoll);

    return m;
  }

  Map<String, dynamic> toJson() {
    if (encryptedWire != null) return Map<String, dynamic>.from(encryptedWire!);
    final d = <String, dynamic>{
      'id': id,
      'channel_id': channelId,
      'author_id': authorId,
      'content': content,
      'type': type,
      'timestamp': timestamp,
      'tts': tts,
      'pinned': pinned,
      'mention_everyone': mentionEveryone,
      'mentions': mentions,
      'mention_roles': mentionRoles,
      'flags': flags,
      'attachments': toJsonList(attachments),
      'embeds': toJsonList(embeds),
    };
    if (spaceId != null) d['space_id'] = spaceId;
    if (editedAt != null) d['edited_at'] = editedAt;
    if (reactions != null) d['reactions'] = toJsonList(reactions!);
    if (replyTo != null) d['reply_to'] = replyTo;
    if (components != null) d['components'] = components;
    if (interaction != null) d['interaction'] = interaction!.toJson();
    if (stickerIds != null) d['sticker_ids'] = stickerIds;
    if (superReactions.isNotEmpty) {
      d['super_reactions'] = toJsonList(superReactions);
    }
    if (stickers.isNotEmpty) d['stickers'] = toJsonList(stickers);
    if (webhookId != null) d['webhook_id'] = webhookId;
    if (webhookAuthorName != null || webhookAuthorAvatar != null) {
      d['webhook_author'] = {
        if (webhookAuthorName != null) 'name': webhookAuthorName,
        if (webhookAuthorAvatar != null) 'avatar': webhookAuthorAvatar,
      };
    }
    if (threadId != null) d['thread_id'] = threadId;
    if (replyCount > 0) d['reply_count'] = replyCount;
    if (lastReplyAt != null) d['last_reply_at'] = lastReplyAt;
    if (threadParticipants.isNotEmpty) {
      d['thread_participants'] = threadParticipants;
    }
    if (title != null) d['title'] = title;
    if (poll != null) d['poll'] = poll!.toJson();
    if (origin != null) d['origin'] = origin;
    return d;
  }

  /// Whether this message is homed on a remote (federated) server.
  bool get isRemote => origin != null || isRemoteId(authorId);

  /// Whether this message is ephemeral (visible only to the invoking member).
  bool get isEphemeral => flags & accordMessageFlagEphemeral != 0;

  /// Whether this message is a deferred "thinking…" placeholder.
  bool get isLoading => flags & accordMessageFlagLoading != 0;

  /// Typed action rows parsed from [components], or empty when absent/malformed.
  List<List<AccordMessageComponent>> get parsedComponents =>
      parseAccordComponents(components);
}
