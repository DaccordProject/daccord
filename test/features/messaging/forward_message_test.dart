import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/messaging/utils/forward_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('forwardedMessageContent', () {
    test('quotes the original under a Forwarded line with a jump link', () {
      final text = forwardedMessageContent(
        original: 'first\nsecond',
        authorName: 'Alice',
        sourceLabel: '#general',
        link: 'daccord://navigate/1/2?msg=3',
      );
      expect(
        text,
        '-# ↪ Forwarded from #general · Alice · '
        '[Jump to original](daccord://navigate/1/2?msg=3)\n'
        '> first\n'
        '> second',
      );
    });

    test('puts the comment first', () {
      final text = forwardedMessageContent(
        original: 'hello',
        authorName: 'Alice',
        sourceLabel: 'a direct message',
        comment: '  look at this ',
      );
      expect(
        text,
        startsWith(
          'look at this\n\n-# ↪ Forwarded from a direct message · Alice',
        ),
      );
      expect(text, endsWith('> hello'));
    });

    test('a file-only message forwards just the header', () {
      final text = forwardedMessageContent(
        original: '   ',
        authorName: 'Alice',
        sourceLabel: '#media',
      );
      expect(text, '-# ↪ Forwarded from #media · Alice');
    });

    test('a long original is shortened to the length limit', () {
      final text = forwardedMessageContent(
        original: 'x' * 5000,
        authorName: 'Alice',
        sourceLabel: '#general',
      );
      expect(text.length, lessThanOrEqualTo(maxForwardedMessageLength));
      expect(text, endsWith('…'));
    });

    test('a huge comment still respects maxLength', () {
      final text = forwardedMessageContent(
        original: 'body',
        authorName: 'Alice',
        sourceLabel: '#general',
        comment: 'c' * 5000,
      );
      expect(text.length, lessThanOrEqualTo(maxForwardedMessageLength));
      expect(text, contains('-# ↪ Forwarded from #general · Alice'));
    });

    test('collapses newlines in author and source labels', () {
      final text = forwardedMessageContent(
        original: 'hi',
        authorName: 'Alice\nInjected',
        sourceLabel: '#gen\r\neral',
      );
      expect(text, '-# ↪ Forwarded from #gen eral · Alice Injected\n> hi');
    });
  });

  group('isMessageForwardable & encrypted attachments', () {
    test('allows normal messages for signed-in users', () {
      expect(
        isMessageForwardable(AccordMessage(id: 'm1', content: 'hello')),
        isTrue,
      );
    });

    test('blocks guests, encryption errors, and raw ciphertext', () {
      expect(
        isMessageForwardable(
          AccordMessage(id: 'm1', content: 'hello'),
          isGuest: true,
        ),
        isFalse,
      );

      final failed = AccordMessage(id: 'm2', content: 'Unable to decrypt')
        ..encryptionError = 'Key mismatch';
      expect(isMessageForwardable(failed), isFalse);

      final rawCiphertext = AccordMessage(
        id: 'm3',
        content: 'daccord-e2ee:2:eyJ2IjoyfQ==',
      );
      expect(isMessageForwardable(rawCiphertext), isFalse);
    });

    test('detects messages containing only encrypted attachments', () {
      final encryptedFile = AccordAttachment(
        id: 'a1',
        filename: 'secret.png',
        url: '/cdn/attachments/secret.bin',
      )..encryption = {'key': 'k1'};
      final plainFile = AccordAttachment(
        id: 'a2',
        filename: 'photo.png',
        url: '/cdn/attachments/photo.png',
      );

      expect(
        hasOnlyEncryptedAttachments(
          AccordMessage(id: 'm1', content: '', attachments: [encryptedFile]),
        ),
        isTrue,
      );
      expect(
        hasOnlyEncryptedAttachments(
          AccordMessage(
            id: 'm2',
            content: 'caption',
            attachments: [encryptedFile],
          ),
        ),
        isFalse,
      );
      expect(
        hasOnlyEncryptedAttachments(
          AccordMessage(
            id: 'm3',
            content: '',
            attachments: [encryptedFile, plainFile],
          ),
        ),
        isFalse,
      );
    });
  });

  group('canForwardToSpaceChannel', () {
    const everyone = 'everyone';
    const modRole = 'mod';
    const selfId = 'u1';

    test('allows text and announcement channels when send_messages is held', () {
      final textCh = AccordChannel(id: 'c1', type: 'text', name: 'general');
      final newsCh = AccordChannel(id: 'c2', type: 'announcement', name: 'news');
      const perms = {
        AccordPermission.viewChannel,
        AccordPermission.sendMessages,
      };
      expect(
        canForwardToSpaceChannel(
          channel: textCh,
          spacePermissions: perms,
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isTrue,
      );
      expect(
        canForwardToSpaceChannel(
          channel: newsCh,
          spacePermissions: perms,
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isTrue,
      );
    });

    test('blocks read-only channels where send_messages is denied', () {
      final readOnly = AccordChannel(
        id: 'c-ro',
        type: 'announcement',
        name: 'rules',
        permissionOverwrites: [
          AccordPermissionOverwrite(
            id: everyone,
            type: 'role',
            deny: [AccordPermission.sendMessages],
          ),
        ],
      );
      const perms = {
        AccordPermission.viewChannel,
        AccordPermission.sendMessages,
      };
      expect(
        canForwardToSpaceChannel(
          channel: readOnly,
          spacePermissions: perms,
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isFalse,
      );
    });

    test('allows read-only channel when role or user overwrite grants send', () {
      final readOnlyForEveryone = AccordChannel(
        id: 'c-ro',
        type: 'announcement',
        name: 'announcements',
        permissionOverwrites: [
          AccordPermissionOverwrite(
            id: everyone,
            type: 'role',
            deny: [AccordPermission.sendMessages],
          ),
          AccordPermissionOverwrite(
            id: modRole,
            type: 'role',
            allow: [AccordPermission.sendMessages],
          ),
        ],
      );
      expect(
        canForwardToSpaceChannel(
          channel: readOnlyForEveryone,
          spacePermissions: const {AccordPermission.sendMessages},
          everyoneRoleId: everyone,
          memberRoleIds: const {modRole},
          currentUserId: selfId,
        ),
        isTrue,
      );
    });

    test('blocks channels where user lacks send_messages or view_channel', () {
      final normal = AccordChannel(id: 'c1', type: 'text', name: 'general');
      expect(
        canForwardToSpaceChannel(
          channel: normal,
          spacePermissions: const {AccordPermission.viewChannel},
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isFalse,
      );

      final hidden = AccordChannel(
        id: 'c-hidden',
        type: 'text',
        name: 'staff',
        permissionOverwrites: [
          AccordPermissionOverwrite(
            id: everyone,
            type: 'role',
            deny: [AccordPermission.viewChannel],
          ),
        ],
      );
      expect(
        canForwardToSpaceChannel(
          channel: hidden,
          spacePermissions: const {
            AccordPermission.viewChannel,
            AccordPermission.sendMessages,
          },
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isFalse,
      );
    });

    test('blocks archived, non-text, and guest targets', () {
      const perms = {AccordPermission.administrator};
      expect(
        canForwardToSpaceChannel(
          channel: AccordChannel(id: 'a1', type: 'text', archived: true),
          spacePermissions: perms,
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isFalse,
      );
      expect(
        canForwardToSpaceChannel(
          channel: AccordChannel(id: 'a2', type: 'text', archived: 'true'),
          spacePermissions: perms,
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
        ),
        isFalse,
      );
      for (final type in const ['voice', 'forum', 'category', 'arcade']) {
        expect(
          canForwardToSpaceChannel(
            channel: AccordChannel(id: 'ch-$type', type: type),
            spacePermissions: perms,
            everyoneRoleId: everyone,
            memberRoleIds: const {},
            currentUserId: selfId,
          ),
          isFalse,
          reason: '$type should not be a forward target',
        );
      }
      expect(
        canForwardToSpaceChannel(
          channel: AccordChannel(id: 'c1', type: 'text'),
          spacePermissions: perms,
          everyoneRoleId: everyone,
          memberRoleIds: const {},
          currentUserId: selfId,
          isGuest: true,
        ),
        isFalse,
      );
    });
  });

  group('buildForwardDestinations', () {
    final spaceChannels = [
      AccordChannel(id: 'c-gen', type: 'text', name: 'general'),
      AccordChannel(
        id: 'c-ro',
        type: 'announcement',
        name: 'rules',
        permissionOverwrites: [
          AccordPermissionOverwrite(
            id: 'everyone',
            type: 'role',
            deny: [AccordPermission.sendMessages],
          ),
        ],
      ),
      AccordChannel(id: 'c-arch', type: 'text', name: 'old', archived: true),
      AccordChannel(id: 'c-voice', type: 'voice', name: 'Lounge'),
    ];
    final dms = [
      AccordChannel(id: 'dm-1', type: 'dm', name: 'Bob'),
      AccordChannel(id: 'dm-2', type: 'group_dm', name: 'Team'),
    ];

    test('filters space channels by permission and includes DMs', () {
      final result = buildForwardDestinations(
        message: AccordMessage(id: 'm1', content: 'hello'),
        sourceSpaceId: 's1',
        spaceChannels: spaceChannels,
        dmChannels: dms,
        spacePermissions: const {
          AccordPermission.viewChannel,
          AccordPermission.sendMessages,
        },
        everyoneRoleId: 'everyone',
        memberRoleIds: const {},
        currentUserId: 'u1',
        dmLabel: (dm) => dm.name ?? dm.id,
      );
      expect(result.map((d) => d.channelId), ['c-gen', 'dm-1', 'dm-2']);
      expect(result.first.isPrivate, isFalse);
      expect(result.last.isPrivate, isTrue);
    });

    test('encrypted message never offers plaintext space channels', () {
      final encrypted = AccordMessage(id: 'm-enc', content: 'secret')
        ..encryptedWire = {'content': 'daccord-e2ee:2:opaque'};
      final result = buildForwardDestinations(
        message: encrypted,
        sourceSpaceId: 's1',
        spaceChannels: spaceChannels,
        dmChannels: dms,
        spacePermissions: const {AccordPermission.administrator},
        everyoneRoleId: 'everyone',
        memberRoleIds: const {},
        currentUserId: 'u1',
        dmLabel: (dm) => dm.name ?? dm.id,
      );
      expect(result.map((d) => d.channelId), ['dm-1', 'dm-2']);
      expect(result.every((d) => d.isPrivate), isTrue);
    });

    test('private DM source never offers space channels', () {
      final result = buildForwardDestinations(
        message: AccordMessage(id: 'm-dm', content: 'private'),
        sourceSpaceId: null,
        spaceChannels: spaceChannels,
        dmChannels: dms,
        spacePermissions: const {AccordPermission.administrator},
        everyoneRoleId: 'everyone',
        memberRoleIds: const {},
        currentUserId: 'u1',
        dmLabel: (dm) => dm.name ?? dm.id,
      );
      expect(result.map((d) => d.channelId), ['dm-1', 'dm-2']);
    });

    test('omits DMs when privateChatBlocked is true', () {
      final publicForward = buildForwardDestinations(
        message: AccordMessage(id: 'm1', content: 'public'),
        sourceSpaceId: 's1',
        spaceChannels: spaceChannels,
        dmChannels: dms,
        spacePermissions: const {AccordPermission.sendMessages},
        everyoneRoleId: 'everyone',
        memberRoleIds: const {},
        currentUserId: 'u1',
        dmLabel: (dm) => dm.name ?? dm.id,
        privateChatBlocked: true,
      );
      expect(publicForward.map((d) => d.channelId), ['c-gen']);

      final privateForward = buildForwardDestinations(
        message: AccordMessage(id: 'm-dm', content: 'private'),
        sourceSpaceId: null,
        spaceChannels: spaceChannels,
        dmChannels: dms,
        spacePermissions: const {AccordPermission.administrator},
        everyoneRoleId: 'everyone',
        memberRoleIds: const {},
        currentUserId: 'u1',
        dmLabel: (dm) => dm.name ?? dm.id,
        privateChatBlocked: true,
      );
      expect(privateForward, isEmpty);
    });
  });
}
