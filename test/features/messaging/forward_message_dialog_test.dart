import 'dart:convert';
import 'dart:typed_data';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/controllers/dm_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/messaging/controllers/hidden_messages.dart';
import 'package:bonfire/features/messaging/views/forward_message_dialog.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _spaceId = 's1';
const _srcChannelId = 'c-src';
const _destChannelId = 'c-dest';
const _readOnlyChannelId = 'c-ro';
const _archivedChannelId = 'c-arch';
const _voiceChannelId = 'c-voice';
const _dmChannelId = 'dm-1';
const _selfId = 'u1';
const _otherId = 'u2';

class _FakeChannels extends AccordChannelsController {
  _FakeChannels(this._initial);

  final List<AccordChannel> _initial;

  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => _initial;
}

class _FakeDmChannels extends DmChannelsController {
  _FakeDmChannels(this._initial);

  final List<AccordChannel>? _initial;

  @override
  List<AccordChannel>? build(String serverKey) => _initial;
}

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _FakeHiddenMessages extends HiddenMessagesController {
  @override
  Set<String> build() => const {};
}

class _FakeBlockedUsers extends BlockedUsersController {
  @override
  Set<String> build(String serverKey) => const {};
}

class _ForwardHarness {
  _ForwardHarness({
    bool isGuest = false,
    List<AccordChannel>? spaceChannels,
    List<AccordChannel>? dmChannels,
    List<Map<String, dynamic>> paneMessages = const [],
  }) {
    final server = AccordServer.fromBaseUrl('https://accord.example.test');
    final channels =
        spaceChannels ??
        [
          AccordChannel(
            id: _srcChannelId,
            spaceId: _spaceId,
            type: 'text',
            name: 'general',
          ),
          AccordChannel(
            id: _destChannelId,
            spaceId: _spaceId,
            type: 'text',
            name: 'random',
          ),
          AccordChannel(
            id: _readOnlyChannelId,
            spaceId: _spaceId,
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
          AccordChannel(
            id: _archivedChannelId,
            spaceId: _spaceId,
            type: 'text',
            name: 'archive',
            archived: true,
          ),
          AccordChannel(
            id: _voiceChannelId,
            spaceId: _spaceId,
            type: 'voice',
            name: 'Lounge',
          ),
        ];
    final dms =
        dmChannels ??
        [
          AccordChannel(
            id: _dmChannelId,
            type: 'dm',
            recipients: [
              AccordUser(id: _selfId, username: 'self'),
              AccordUser(id: _otherId, username: 'bob', displayName: 'Bob'),
            ],
          ),
        ];

    final responder = MockClient((request) async {
      requests.add((
        method: request.method,
        path: request.url.path,
        body: request.body,
      ));
      if (request.method == 'GET' &&
          request.url.path.endsWith('/channels/$_srcChannelId/messages')) {
        return http.Response(
          jsonEncode(paneMessages),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && request.url.path.endsWith('/messages')) {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 'm-forwarded',
            'channel_id': request.url.pathSegments[request.url.pathSegments.length - 2],
            'author_id': _selfId,
            'content': sent['content'] ?? '',
            'timestamp': '2026-01-01T12:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' &&
          request.url.path.endsWith('/messages/upload')) {
        return http.Response(
          jsonEncode({
            'id': 'm-forwarded-file',
            'channel_id': request.url.pathSegments[request.url.pathSegments.length - 3],
            'author_id': _selfId,
            'content': 'uploaded',
            'timestamp': '2026-01-01T12:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    client = AccordClient(
      token: 'test-token',
      tokenType: 'Bearer',
      baseUrl: server.baseUrl,
      gatewayUrl: server.gatewayUrl,
      cdnUrl: server.cdnUrl,
      httpClient: responder,
    );
    final space = AccordSpace(
      id: _spaceId,
      ownerId: 'owner',
      roles: [
        AccordRole(
          id: 'everyone',
          name: '@everyone',
          position: 0,
          permissions: [
            AccordPermission.viewChannel,
            AccordPermission.sendMessages,
          ],
        ),
      ],
    );
    container = ProviderContainer(
      overrides: [
        accordAuthProvider.overrideWithValue(
          AccordAuthLoggedIn(
            client: client,
            session: AccordSession(
              server: server,
              token: 'test-token',
              userId: _selfId,
              username: 'self',
              isGuest: isGuest,
            ),
          ),
        ),
        settingsControllerProvider.overrideWith(_FakeSettingsController.new),
        spacesControllerProvider.overrideWithValue([space]),
        accordChannelsControllerProvider(
          '',
          _spaceId,
        ).overrideWith(() => _FakeChannels(channels)),
        dmChannelsControllerProvider(
          '',
        ).overrideWith(() => _FakeDmChannels(dms)),
        accordMembersControllerProvider('', _spaceId).overrideWithValue({
          _selfId: AccordMember(userId: _selfId, spaceId: _spaceId),
        }),
        hiddenMessagesControllerProvider.overrideWith(_FakeHiddenMessages.new),
        blockedUsersControllerProvider(
          '',
        ).overrideWith(_FakeBlockedUsers.new),
      ],
    );
  }

  final List<({String method, String path, String body})> requests = [];
  late final AccordClient client;
  late final ProviderContainer container;

  void dispose() => client.dispose();
}

Future<void> _tick(WidgetTester tester, {int frames = 10}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets(
    'filters out read-only/archived/voice channels and forwards with comment and jump link',
    (tester) async {
      final harness = _ForwardHarness();
      addTearDown(harness.dispose);
      final message = AccordMessage(
        id: 'm1',
        channelId: _srcChannelId,
        spaceId: _spaceId,
        authorId: _otherId,
        content: 'Important update',
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showForwardMessageDialog(
                    context,
                    message: message,
                    authorName: 'Bob',
                    sourceLabel: '#general',
                    spaceId: _spaceId,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await _tick(tester);

      // Permitted channels and DMs appear; read-only, archived, and voice do not.
      expect(find.byKey(const ValueKey('forward-to-$_destChannelId')), findsOneWidget);
      expect(find.byKey(const ValueKey('forward-to-$_dmChannelId')), findsOneWidget);
      expect(find.byKey(const ValueKey('forward-to-$_readOnlyChannelId')), findsNothing);
      expect(find.byKey(const ValueKey('forward-to-$_archivedChannelId')), findsNothing);
      expect(find.byKey(const ValueKey('forward-to-$_voiceChannelId')), findsNothing);

      // Filter, pick #random, add a comment, and forward.
      await tester.enterText(find.byKey(const Key('forward-filter')), 'rand');
      await tester.pump();
      expect(find.byKey(const ValueKey('forward-to-$_destChannelId')), findsOneWidget);
      expect(find.byKey(const ValueKey('forward-to-$_dmChannelId')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('forward-to-$_destChannelId')));
      await tester.enterText(
        find.byKey(const Key('forward-comment')),
        'FYI everyone',
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('forward-send')));
      await _tick(tester);

      final post = harness.requests.singleWhere(
        (r) => r.method == 'POST' && r.path.endsWith('/channels/$_destChannelId/messages'),
      );
      final body = jsonDecode(post.body) as Map<String, dynamic>;
      expect(
        body['content'],
        'FYI everyone\n\n'
        '-# ↪ Forwarded from #general · Bob · '
        '[Jump to original](daccord://navigate/$_spaceId/$_srcChannelId?msg=m1)\n'
        '> Important update',
      );
      expect(find.text('Message forwarded'), findsOneWidget);
    },
  );

  testWidgets(
    're-uploads trusted CDN attachments and skips encrypted attachments without fetching them',
    (tester) async {
      final harness = _ForwardHarness();
      addTearDown(harness.dispose);
      final fetchedUrls = <Uri>[];
      final attachmentHttp = MockClient((request) async {
        fetchedUrls.add(request.url);
        return http.Response.bytes(Uint8List.fromList([1, 2, 3, 4]), 200);
      });
      addTearDown(attachmentHttp.close);

      final encryptedAttachment = AccordAttachment(
        id: 'a-enc',
        filename: 'secret.bin',
        url: '/cdn/attachments/secret.bin',
      )..encryption = {'key': 'k1'};
      final plainAttachment = AccordAttachment(
        id: 'a-plain',
        filename: 'photo.png',
        contentType: 'image/png',
        url: '/cdn/attachments/photo.png',
      );
      final message = AccordMessage(
        id: 'm2',
        channelId: _srcChannelId,
        spaceId: _spaceId,
        authorId: _otherId,
        content: 'See attached',
        attachments: [plainAttachment, encryptedAttachment],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showForwardMessageDialog(
                    context,
                    message: message,
                    authorName: 'Bob',
                    sourceLabel: '#general',
                    spaceId: _spaceId,
                    httpClient: attachmentHttp,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await _tick(tester);

      expect(
        find.text('1 encrypted file will not be forwarded.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('forward-to-$_destChannelId')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('forward-send')));
      await _tick(tester);

      expect(
        fetchedUrls.map((u) => u.path),
        ['/cdn/attachments/photo.png'],
      );
      expect(
        harness.requests.any(
          (r) =>
              r.method == 'POST' &&
              r.path.endsWith('/channels/$_destChannelId/messages/upload'),
        ),
        isTrue,
      );
      expect(
        find.text('Message forwarded (1 encrypted file not forwarded)'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'encrypted DM message only offers private chats and omits space jump link',
    (tester) async {
      final harness = _ForwardHarness();
      addTearDown(harness.dispose);
      final encryptedMessage = AccordMessage(
        id: 'm-e2ee',
        channelId: _dmChannelId,
        authorId: _otherId,
        content: 'Top secret',
      )..encryptedWire = {'content': 'daccord-e2ee:2:opaque'};

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showForwardMessageDialog(
                    context,
                    message: encryptedMessage,
                    authorName: 'Bob',
                    sourceLabel: 'a direct message',
                    spaceId: null,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await _tick(tester);

      expect(
        find.textContaining('End-to-end encrypted — can only be forwarded to private chats.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('forward-to-$_destChannelId')), findsNothing);
      expect(find.byKey(const ValueKey('forward-to-$_dmChannelId')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('forward-to-$_dmChannelId')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('forward-send')));
      await _tick(tester);

      final post = harness.requests.singleWhere(
        (r) => r.method == 'POST' && r.path.endsWith('/channels/$_dmChannelId/messages'),
      );
      final body = jsonDecode(post.body) as Map<String, dynamic>;
      expect(body['content'], isNot(contains('daccord://navigate')));
      expect(
        body['content'],
        '-# ↪ Forwarded from a direct message · Bob\n> Top secret',
      );
    },
  );

  testWidgets(
    'encrypted-attachment-only message warns user and keeps Forward disabled',
    (tester) async {
      final harness = _ForwardHarness();
      addTearDown(harness.dispose);
      final encryptedOnly = AccordMessage(
        id: 'm-enc-file',
        channelId: _dmChannelId,
        authorId: _otherId,
        content: '',
        attachments: [
          AccordAttachment(
            id: 'a1',
            filename: 'key.pdf',
            url: '/cdn/attachments/key.bin',
          )..encryption = {'key': 'k1'},
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showForwardMessageDialog(
                    context,
                    message: encryptedOnly,
                    authorName: 'Bob',
                    sourceLabel: 'a direct message',
                    spaceId: null,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await _tick(tester);

      expect(
        find.text(
          'This message only contains encrypted attachments, which cannot be forwarded.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('forward-to-$_dmChannelId')));
      await tester.pump();

      final button = tester.widget<FilledButton>(
        find.byKey(const Key('forward-send')),
      );
      expect(button.onPressed, isNull);
    },
  );

  testWidgets('renders cleanly on narrow mobile viewport without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final harness = _ForwardHarness();
    addTearDown(harness.dispose);
    final message = AccordMessage(
      id: 'm1',
      channelId: _srcChannelId,
      spaceId: _spaceId,
      authorId: _otherId,
      content: 'Mobile test',
    );
    late bool desktopLayout;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                desktopLayout = shouldUseDesktopLayout(context);
                return ElevatedButton(
                  onPressed: () => showForwardMessageDialog(
                    context,
                    message: message,
                    authorName: 'Bob',
                    sourceLabel: '#general',
                    spaceId: _spaceId,
                  ),
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await _tick(tester);

    expect(
      find.byType(desktopLayout ? Dialog : BottomSheet),
      findsOneWidget,
    );
    expect(find.byKey(const Key('forward-filter')), findsOneWidget);
    expect(find.byKey(const Key('forward-send')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'message actions menu exposes Forward and Copy message link (and hides Forward for guests)',
    (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final harness = _ForwardHarness(
        paneMessages: [
          {
            'id': 'm99',
            'channel_id': _srcChannelId,
            'space_id': _spaceId,
            'author_id': _otherId,
            'content': 'Share me',
            'timestamp': '2026-01-01T10:00:00Z',
          },
        ],
      );
      addTearDown(harness.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: MessagePane(
                channel: AccordChannel(
                  id: _srcChannelId,
                  spaceId: _spaceId,
                  name: 'general',
                ),
                channelId: _srcChannelId,
                spaceId: _spaceId,
              ),
            ),
          ),
        ),
      );
      await _tick(tester);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('m99')),
          matching: find.byTooltip('Message actions'),
        ),
      );
      await _tick(tester);

      expect(
        find.widgetWithText(PopupMenuItem<String>, 'Forward'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(PopupMenuItem<String>, 'Copy message link'),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(PopupMenuItem<String>, 'Copy message link'),
      );
      await _tick(tester);
      expect(copiedText, 'daccord://navigate/$_spaceId/$_srcChannelId?msg=m99');
      expect(find.text('Message link copied'), findsOneWidget);
    },
  );

  testWidgets(
    'guest session hides Forward while keeping Copy message link in MessagePane',
    (tester) async {
      final guestHarness = _ForwardHarness(
        isGuest: true,
        paneMessages: [
          {
            'id': 'm100',
            'channel_id': _srcChannelId,
            'space_id': _spaceId,
            'author_id': _otherId,
            'content': 'Guest readable',
            'timestamp': '2026-01-01T10:00:00Z',
          },
        ],
      );
      addTearDown(guestHarness.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: guestHarness.container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: MessagePane(
                channel: AccordChannel(
                  id: _srcChannelId,
                  spaceId: _spaceId,
                  name: 'general',
                ),
                channelId: _srcChannelId,
                spaceId: _spaceId,
              ),
            ),
          ),
        ),
      );
      await _tick(tester);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('m100')),
          matching: find.byTooltip('Message actions'),
        ),
      );
      await _tick(tester);

      expect(
        find.widgetWithText(PopupMenuItem<String>, 'Forward'),
        findsNothing,
      );
      expect(
        find.widgetWithText(PopupMenuItem<String>, 'Copy message link'),
        findsOneWidget,
      );
    },
  );
}
