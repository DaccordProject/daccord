import 'package:accordkit/accordkit.dart';
import 'package:test/test.dart';

void main() {
  group('space ID compatibility', () {
    final parsers = <String, String? Function(Map<String, dynamic>)>{
      'channel': (json) => AccordChannel.fromJson(json).spaceId,
      'invite': (json) => AccordInvite.fromJson(json).spaceId,
      'member': (json) => AccordMember.fromJson(json).spaceId,
      'presence': (json) => AccordPresence.fromJson(json).spaceId,
      'report': (json) => AccordReport.fromJson(json).spaceId,
      'voice state': (json) => AccordVoiceState.fromJson(json).spaceId,
    };
    for (final entry in parsers.entries) {
      test('${entry.key} accepts the legacy guild_id alias', () {
        expect(entry.value({'guild_id': 7}), '7');
        expect(entry.value({'space_id': null, 'guild_id': 7}), '7');
      });
      test('${entry.key} prefers space_id when both are present', () {
        expect(entry.value({'space_id': '8', 'guild_id': '7'}), '8');
      });
    }
  });

  group('AccordUser', () {
    test('parses fields and coerces int id to string', () {
      final u = AccordUser.fromJson({
        'id': 123,
        'username': 'alice',
        'display_name': 'Alice',
        'bot': true,
        'flags': 5,
        'is_admin': true,
      });
      expect(u.id, '123');
      expect(u.username, 'alice');
      expect(u.displayName, 'Alice');
      expect(u.bot, isTrue);
      expect(u.flags, 5);
      expect(u.isAdmin, isTrue);
    });

    test('toJson omits null optionals', () {
      final u = AccordUser(id: '1', username: 'bob');
      final j = u.toJson();
      expect(j['id'], '1');
      expect(j.containsKey('display_name'), isFalse);
      expect(j.containsKey('avatar'), isFalse);
      // A local user has no origin and omits it.
      expect(j.containsKey('origin'), isFalse);
    });
  });

  group('federation origin', () {
    test('user round-trips origin', () {
      final u = AccordUser.fromJson({
        'id': '123@b.example',
        'username': 'alice@b.example',
        'origin': 'b.example',
      });
      expect(u.origin, 'b.example');
      expect(u.toJson()['origin'], 'b.example');
    });

    test('member infers origin from a qualified user id', () {
      final m = AccordMember.fromJson({
        'space_id': '7@b.example',
        'user': {'id': '123@b.example', 'username': 'alice@b.example'},
      });
      expect(m.isRemote, isTrue);
      expect(m.homeDomain, 'b.example');
    });

    test('local member is not remote', () {
      final m = AccordMember.fromJson({
        'space_id': '7',
        'user': {'id': '123', 'username': 'bob'},
      });
      expect(m.isRemote, isFalse);
      expect(m.homeDomain, isNull);
      expect(m.toJson().containsKey('origin'), isFalse);
    });

    test('message infers origin from a qualified author id', () {
      final msg = AccordMessage.fromJson({
        'id': '9@b.example',
        'channel_id': '5@b.example',
        'author': {'id': '123@b.example'},
        'content': 'hi',
      });
      expect(msg.isRemote, isTrue);
      expect(msg.origin, 'b.example');
      // Dedup/ordering keys keep the full qualified author id.
      expect(msg.authorId, '123@b.example');
    });

    test('space exposes origin and isRemote', () {
      final s = AccordSpace.fromJson({
        'id': '7@b.example',
        'name': 'Remote',
        'origin': 'b.example',
      });
      expect(s.isRemote, isTrue);
      expect(s.toJson()['origin'], 'b.example');
    });

    test('cross-server DM channel carries a qualified id and remote recipient',
        () {
      // A replica DM channel: qualified channel id, and the remote participant
      // resolves their home domain from their own qualified id.
      final c = AccordChannel.fromJson({
        'id': '50@b.example',
        'type': 'dm',
        'recipients': [
          {'id': '123@b.example', 'username': 'alice'},
        ],
      });
      expect(c.id, '50@b.example');
      final recipient = c.recipients!.single;
      expect(recipient.id, '123@b.example');
      expect(domainOf(recipient.id), 'b.example');
    });
  });

  group('AccordChannel', () {
    test('parses space_id and overwrites', () {
      final c = AccordChannel.fromJson({
        'id': '1',
        'space_id': '7',
        'rate_limit_per_user': 5,
        'permission_overwrites': [
          {'id': '3', 'type': 'member', 'allow': [], 'deny': []},
        ],
      });
      expect(c.spaceId, '7');
      expect(c.rateLimit, 5);
      expect(c.rateLimitSeconds, 5);
      expect(c.permissionOverwrites.single.type, 'user');
    });

    test('rateLimitSeconds parses slowmode tolerantly and clamps it', () {
      int seconds(Object? raw) =>
          AccordChannel.fromJson({'id': '1', 'rate_limit': raw})
              .rateLimitSeconds;
      expect(seconds(null), 0);
      expect(seconds(0), 0);
      expect(seconds(-5), 0);
      expect(seconds(30), 30);
      expect(seconds(30.9), 30);
      expect(seconds(' 45 '), 45);
      expect(seconds('never'), 0);
      expect(seconds(true), 0);
      expect(seconds(21600), 21600);
      expect(seconds(99999), AccordChannel.maxRateLimitSeconds);
      expect(AccordChannel.fromJson({'id': '1'}).rateLimitSeconds, 0);
    });

    test('userLimitCount parses voice channel user limits tolerantly', () {
      int limit(Object? raw) =>
          AccordChannel.fromJson({'id': '1', 'user_limit': raw}).userLimitCount;
      expect(limit(null), 0);
      expect(limit(0), 0);
      expect(limit(-3), 0);
      expect(limit(10), 10);
      expect(limit(4.9), 4);
      expect(limit(' 25 '), 25);
      expect(limit('none'), 0);
      expect(limit(true), 0);
      expect(AccordChannel.fromJson({'id': '1'}).userLimitCount, 0);
    });

    test('roundtrips recipients', () {
      final c = AccordChannel.fromJson({
        'id': '1',
        'type': 'group_dm',
        'recipients': [
          {'id': '2', 'username': 'x'},
        ],
      });
      expect(c.recipients!.single.username, 'x');
      final j = c.toJson();
      expect((j['recipients'] as List).single['username'], 'x');
    });
  });

  group('AccordMessage', () {
    test('parses author, mentions, attachments, embeds, reply_to', () {
      final m = AccordMessage.fromJson({
        'id': '10',
        'channel_id': '5',
        'guild_id': '7',
        'author': {'id': '2'},
        'content': 'hello',
        'mentions': [
          {'id': '3'},
          '4',
        ],
        'mention_roles': [9],
        'attachments': [
          {'id': '1', 'filename': 'a.png', 'size': 10, 'url': 'u'},
        ],
        'embeds': [
          {'title': 'T'},
        ],
        'message_reference': {'message_id': '99'},
        'reactions': [
          {'emoji': '👍', 'count': 2, 'me': true},
        ],
      });
      expect(m.spaceId, '7');
      expect(m.authorId, '2');
      expect(m.mentions, ['3', '4']);
      expect(m.mentionRoles, ['9']);
      expect(m.attachments.single.filename, 'a.png');
      expect(m.embeds.single.title, 'T');
      expect(m.replyTo, '99');
      expect(m.reactions!.single.count, 2);
      expect(m.reactions!.single.includesMe, isTrue);
    });

    test('toJson includes attachments/embeds and omits empty extras', () {
      final m = AccordMessage(id: '1', channelId: '2', content: 'hi');
      final j = m.toJson();
      expect(j['attachments'], isEmpty);
      expect(j['embeds'], isEmpty);
      expect(j.containsKey('reply_count'), isFalse);
      expect(j.containsKey('thread_participants'), isFalse);
      expect(j.containsKey('super_reactions'), isFalse);
    });

    test('parses and serialises super_reactions apart from reactions', () {
      final m = AccordMessage.fromJson({
        'id': 'm1',
        'channel_id': 'c1',
        'content': 'hi',
        'reactions': [
          {'emoji': '🔥', 'count': 1, 'me': false},
        ],
        'super_reactions': [
          {'emoji': '🔥', 'count': 2, 'me': true},
          {'emoji': 'party:42', 'count': 3, 'me': false},
        ],
      });
      expect(m.reactions!.single.count, 1);
      expect(m.superReactions.length, 2);
      expect(m.superReactions[0].emoji, '🔥');
      expect(m.superReactions[0].count, 2);
      expect(m.superReactions[0].me, isTrue);
      expect(m.superReactions[1].emoji, 'party:42');
      expect(m.superReactions[1].count, 3);
      expect(m.superReactions[1].me, isFalse);

      final roundTripped = AccordMessage.fromJson(m.toJson());
      expect(roundTripped.superReactions.length, 2);
      expect(roundTripped.superReactions[0].emoji, '🔥');
      expect(roundTripped.superReactions[0].me, isTrue);
      expect(roundTripped.superReactions[1].emoji, 'party:42');
    });
  });

  group('AccordMember', () {
    test('reads nested user and nick alias', () {
      final m = AccordMember.fromJson({
        'user': {'id': '2', 'username': 'x'},
        'space_id': '7',
        'nick': 'Nicky',
        'roles': [1, 2],
        'communication_disabled_until': 'soon',
      });
      expect(m.userId, '2');
      expect(m.user!.username, 'x');
      expect(m.spaceId, '7');
      expect(m.nickname, 'Nicky');
      expect(m.roles, ['1', '2']);
      expect(m.timedOutUntil, 'soon');
    });
  });

  group('AccordEmbed builder', () {
    test('chains setters and serialises', () {
      final e = AccordEmbed.build()
          .setTitle('Title')
          .setDescription('Desc')
          .setColor(0xFF0000)
          .addField('k', 'v', inline: true)
          .setFooter('foot', iconUrl: 'icon')
          .setAuthor('auth');
      final j = e.toJson();
      expect(j['title'], 'Title');
      expect(j['color'], 0xFF0000);
      expect((j['fields'] as List).single['inline'], isTrue);
      expect((j['footer'] as Map)['icon_url'], 'icon');
      expect((j['author'] as Map)['name'], 'auth');
    });
  });

  group('AccordEmoji', () {
    test('null id stays null, roles aliased', () {
      final e = AccordEmoji.fromJson({
        'name': 'smile',
        'roles': [1, 2],
      });
      expect(e.id, isNull);
      expect(e.roleIds, ['1', '2']);
      expect(e.toJson().containsKey('id'), isFalse);
    });
  });

  group('AccordReaction', () {
    test('string emoji shorthand', () {
      final r = AccordReaction.fromJson({'emoji': '🔥', 'count': 1});
      expect(r.emoji['id'], isNull);
      expect(r.emoji['name'], '🔥');
    });

    test('splits custom emoji token name:id', () {
      final r = AccordReaction.fromJson(
          {'emoji': 'cube2:323038910819074048', 'count': 1});
      expect(r.emoji['id'], '323038910819074048');
      expect(r.emoji['name'], 'cube2');
    });

    test('non-numeric tail after colon stays part of the name', () {
      final r = AccordReaction.fromJson({'emoji': ':hamburger:', 'count': 1});
      expect(r.emoji['id'], isNull);
      expect(r.emoji['name'], ':hamburger:');
    });

    test('map emoji keeps explicit id and name', () {
      final r = AccordReaction.fromJson({
        'emoji': {'id': '42', 'name': 'cube2'},
        'count': 1,
      });
      expect(r.emoji['id'], '42');
      expect(r.emoji['name'], 'cube2');
    });
  });

  group('AccordSuperReaction', () {
    test('parses and serialises emoji, count and me flag', () {
      final s = AccordSuperReaction.fromJson({
        'emoji': 'party:42',
        'count': 4,
        'me': true,
      });
      expect(s.emoji, 'party:42');
      expect(s.count, 4);
      expect(s.me, isTrue);
      expect(s.toJson(), {'emoji': 'party:42', 'count': 4, 'me': true});
    });

    test('accepts includes_me alias when me is absent', () {
      final s = AccordSuperReaction.fromJson({
        'emoji': '🔥',
        'count': 1,
        'includes_me': true,
      });
      expect(s.me, isTrue);
    });
  });

  group('AccordSpace', () {
    test('parses roles and emojis', () {
      final s = AccordSpace.fromJson({
        'id': '1',
        'name': 'Space',
        'roles': [
          {'id': '1', 'name': 'admin'},
        ],
        'emojis': [
          {'id': '2', 'name': 'e'},
        ],
        'member_count': 3,
        'presence_count': 2,
      });
      expect(s.roles.single.name, 'admin');
      expect(s.emojis.single.name, 'e');
      expect(s.memberCount, 3);
      expect(s.presenceCount, 2);
    });
  });

  group('AccordVoiceServerUpdate', () {
    test('aliases url/endpoint and nested voice_state', () {
      final v = AccordVoiceServerUpdate.fromJson({
        'space_id': '1',
        'channel_id': '2',
        'backend': 'livekit',
        'url': 'wss://lk',
        'endpoint': 'sfu',
        'voice_state': {'user_id': '9', 'channel_id': '2'},
      });
      expect(v.livekitUrl, 'wss://lk');
      expect(v.sfuEndpoint, 'sfu');
      expect(v.voiceState!.userId, '9');
      expect(v.moved, isFalse);
      expect(v.fromChannelId, isNull);
      expect(v.toJson().containsKey('moved'), isFalse);
      expect(v.toJson().containsKey('from_channel_id'), isFalse);
    });

    test('parses and round-trips moderator move fields', () {
      final v = AccordVoiceServerUpdate.fromJson({
        'space_id': '1',
        'channel_id': 'c2',
        'from_channel_id': 42,
        'moved': true,
        'url': 'wss://lk',
        'token': 'tok',
      });
      expect(v.moved, isTrue);
      expect(v.fromChannelId, '42');
      final j = v.toJson();
      expect(j['moved'], isTrue);
      expect(j['from_channel_id'], '42');
    });
  });

  group('AccordAutomodUploadStatus', () {
    test('parses the gateway payload (ids + status, no reason)', () {
      final s = AccordAutomodUploadStatus.fromJson({
        'id': 'u1',
        'message_id': 'm1',
        'channel_id': 'c1',
        'space_id': 's1',
        'status': 'quarantined',
      });
      expect(s.id, 'u1');
      expect(s.messageId, 'm1');
      expect(s.channelId, 'c1');
      expect(s.spaceId, 's1');
      expect(s.status, AutomodUploadStatus.quarantined);
      expect(s.toJson(), {
        'id': 'u1',
        'message_id': 'm1',
        'channel_id': 'c1',
        'space_id': 's1',
        'status': 'quarantined',
      });
    });

    test('a DM upload has no space and int ids are coerced', () {
      final s = AccordAutomodUploadStatus.fromJson({
        'id': 7,
        'message_id': 8,
        'channel_id': 9,
        'space_id': null,
        'status': 'published',
      });
      expect(s.id, '7');
      expect(s.messageId, '8');
      expect(s.channelId, '9');
      expect(s.spaceId, isNull);
      expect(s.status, AutomodUploadStatus.published);
      expect(s.toJson().containsKey('space_id'), isFalse);
    });

    test('a missing status reads as pending', () {
      expect(
        AccordAutomodUploadStatus.fromJson({'id': 'u1'}).status,
        AutomodUploadStatus.pending,
      );
    });
  });

  group('AccordAutomodUpload', () {
    test('parses status details and blanks empty reason/rule', () {
      final u = AccordAutomodUpload.fromJson({
        'id': 'u1',
        'message_id': 'm1',
        'status': 'rejected',
        'reason': '',
        'rule_id': null,
        'expires_at': null,
      });
      expect(u.status, AutomodUploadStatus.rejected);
      expect(u.reason, isNull);
      expect(u.ruleId, isNull);
      expect(u.expiresAt, isNull);
      expect(
          u.toJson(), {'id': 'u1', 'message_id': 'm1', 'status': 'rejected'});
    });
  });

  group('AutomodUploadStatus', () {
    test('classifies outstanding vs refused', () {
      expect(AutomodUploadStatus.isOutstanding('pending'), isTrue);
      expect(AutomodUploadStatus.isOutstanding('quarantined'), isTrue);
      expect(AutomodUploadStatus.isOutstanding('published'), isFalse);
      expect(AutomodUploadStatus.isRefused('rejected'), isTrue);
      expect(AutomodUploadStatus.isRefused('removed'), isTrue);
      expect(AutomodUploadStatus.isRefused('published'), isFalse);
      expect(AutomodUploadStatus.isRefused('pending'), isFalse);
    });
  });

  group('AccordVoiceState', () {
    test('nullable channel_id', () {
      final v = AccordVoiceState.fromJson({'user_id': '1'});
      expect(v.channelId, isNull);
      expect(v.toJson().containsKey('channel_id'), isFalse);
    });
  });

  group('AccordRelationship', () {
    test('extracts user status/activities', () {
      final r = AccordRelationship.fromJson({
        'id': '1',
        'type': 1,
        'user': {
          'id': '2',
          'username': 'x',
          'status': 'online',
          'activities': [
            {'name': 'game'},
          ],
        },
      });
      expect(r.type, 1);
      expect(r.user!.id, '2');
      expect(r.userStatus, 'online');
      expect(r.userActivities, hasLength(1));
    });
  });

  group('AccordInvite', () {
    test('inviter object', () {
      final i = AccordInvite.fromJson({
        'code': 'abc',
        'space_id': '7',
        'channel_id': '5',
        'inviter': {'id': '2'},
      });
      expect(i.spaceId, '7');
      expect(i.inviterId, '2');
    });
  });

  group('AccordReport', () {
    test('leniently parses fields and derives a directly targeted user', () {
      final report = AccordReport.fromJson({
        'id': 12,
        'space_id': 7,
        'reporter_id': 3,
        'target_type': 'member',
        'target_id': 9,
        'category': 'spam',
        'status': 'pending',
      });

      expect(report.id, '12');
      expect(report.spaceId, '7');
      expect(report.reporterId, '3');
      expect(report.reportedUserId, '9');
      expect(report.channelId, isNull);
      expect(report.toJson().containsKey('channel_id'), isFalse);
    });

    test('retains legacy reported-user attribution for message reports', () {
      final report = AccordReport.fromJson({
        'id': '12',
        'target_type': 'message',
        'target_id': '44',
        'author_id': 9,
      });

      expect(report.reportedUserId, '9');
      expect(report.toJson()['reported_user_id'], '9');
    });
  });

  group('AccordActivity', () {
    test('roundtrip', () {
      final a = AccordActivity.fromJson({'name': 'g', 'type': 'streaming'});
      expect(a.toJson()['type'], 'streaming');
    });
  });

  group('AccordAuditLogEntry / AccordRole / AccordSound', () {
    test('audit log entry', () {
      final e = AccordAuditLogEntry.fromJson({
        'id': '1',
        'user_id': '2',
        'action_type': 'ban',
      });
      expect(e.toJson()['action_type'], 'ban');
    });

    test('role permissions list', () {
      final r = AccordRole.fromJson({
        'id': '1',
        'name': 'r',
        'permissions': ['administrator'],
      });
      expect(r.permissions, ['administrator']);
    });

    test('sound volume coercion', () {
      final s = AccordSound.fromJson({'name': 's', 'volume': 1});
      expect(s.volume, 1.0);
    });
  });

  group('AccordVoiceState stage fields', () {
    test('parses suppress and request_to_speak_timestamp and round-trips', () {
      final vs = AccordVoiceState.fromJson({
        'user_id': '42',
        'space_id': '7',
        'channel_id': '9',
        'session_id': 'sess-1',
        'suppress': true,
        'request_to_speak_timestamp': '2026-10-24T10:00:00Z',
      });
      expect(vs.suppress, isTrue);
      expect(vs.requestToSpeakTimestamp, '2026-10-24T10:00:00Z');
      final json = vs.toJson();
      expect(json['suppress'], isTrue);
      expect(json['request_to_speak_timestamp'], '2026-10-24T10:00:00Z');
    });

    test('omits request_to_speak_timestamp when unset', () {
      final vs = AccordVoiceState.fromJson({
        'user_id': '42',
        'session_id': 'sess-1',
        'suppress': true,
      });
      expect(vs.suppress, isTrue);
      expect(vs.requestToSpeakTimestamp, isNull);
      expect(vs.toJson().containsKey('request_to_speak_timestamp'), isFalse);
    });
  });
}
