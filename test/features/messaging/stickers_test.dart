import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/messaging/controllers/space_stickers.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/messaging/views/stickers.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Stickers extends SpaceStickersController {
  _Stickers(this.stickers);
  final List<AccordSticker> stickers;

  @override
  List<AccordSticker>? build(String serverKey, String spaceId) => stickers;
}

class _Settings extends SettingsController {
  _Settings({this.reducedMotion = false});
  final bool reducedMotion;

  @override
  AccordSettings build() => AccordSettings(reducedMotion: reducedMotion);
}

AccordSticker _sticker(
  String id, {
  String? name,
  String? tags,
  String? image = '/cdn/emojis/s1/x.png',
  String format = 'png',
}) => AccordSticker.fromJson({
  'id': id,
  'space_id': 's1',
  'name': name ?? 'Party $id',
  'tags': tags,
  'image': image,
  'format': format,
});

AccordAuthLoggedIn _loggedIn(AccordClient client, AccordServer server) =>
    AccordAuthLoggedIn(
      client: client,
      session: AccordSession(
        server: server,
        token: 't',
        userId: 'u',
        username: 'u',
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  test('stickerUrl resolves CDN paths and rejects deleted or unsafe URIs', () {
    expect(
      stickerUrl(_sticker('a'), 'https://chat.example/cdn'),
      'https://chat.example/cdn/emojis/s1/x.png',
    );
    expect(
      stickerUrl(_sticker('b', image: null), 'https://chat.example/cdn'),
      isNull,
    );
    expect(
      stickerUrl(
        _sticker('c', image: 'file:///tmp/secret.png'),
        'https://chat.example/cdn',
      ),
      isNull,
    );
    expect(
      stickerUrl(
        _sticker('d', image: r'\\server\share\pixel.png'),
        'https://chat.example/cdn',
      ),
      isNull,
    );
  });

  test('SpaceStickersController upserts, replaces, and removes stickers', () {
    final container = ProviderContainer(
      overrides: [
        spaceStickersControllerProvider(
          'k',
          's1',
        ).overrideWith(() => _Stickers([_sticker('a')])),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(
      spaceStickersControllerProvider('k', 's1').notifier,
    );
    controller.upsert(_sticker('b'));
    controller.upsert(
      AccordSticker.fromJson({'id': 'a', 'name': 'Renamed', 'image': '/x.png'}),
    );
    final names = container
        .read(spaceStickersControllerProvider('k', 's1'))!
        .map((s) => s.name);
    expect(names, ['Renamed', 'Party b']);

    controller.remove('a');
    expect(
      container.read(spaceStickersControllerProvider('k', 's1')),
      hasLength(1),
    );
  });

  group('MessageSticker', () {
    testWidgets('renders trusted CDN sticker immediately without consent', (
      tester,
    ) async {
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(token: 't', baseUrl: server.baseUrl);
      addTearDown(client.dispose);

      String? builtUrl;
      bool? builtReducedMotion;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
            settingsControllerProvider.overrideWith(_Settings.new),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: MessageSticker(
                sticker: _sticker('a'),
                imageBuilder: (_, url, reduced) {
                  builtUrl = url;
                  builtReducedMotion = reduced;
                  return const Text('rendered-sticker');
                },
              ),
            ),
          ),
        ),
      );

      expect(builtUrl, 'https://chat.example/cdn/emojis/s1/x.png');
      expect(builtReducedMotion, isFalse);
      expect(find.text('rendered-sticker'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('load-external-message-image')),
        findsNothing,
      );
    });

    testWidgets(
      'gates third-party sticker image behind MessageMediaGate consent',
      (tester) async {
        final server = AccordServer.fromBaseUrl('https://chat.example');
        final client = AccordClient(token: 't', baseUrl: server.baseUrl);
        addTearDown(client.dispose);

        final builtUrls = <String>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
              settingsControllerProvider.overrideWith(_Settings.new),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: MessageSticker(
                  sticker: _sticker(
                    'ext',
                    image: 'https://tracker.example/sticker.png',
                  ),
                  imageBuilder: (_, url, _) {
                    builtUrls.add(url);
                    return const Text('external-rendered');
                  },
                ),
              ),
            ),
          ),
        );

        expect(builtUrls, isEmpty);
        expect(
          find.text('Load external image from tracker.example'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('load-external-message-image')),
        );
        await tester.pump();

        expect(builtUrls, ['https://tracker.example/sticker.png']);
        expect(find.text('external-rendered'), findsOneWidget);
      },
    );

    testWidgets('shows name fallback for deleted or blocked sticker URIs', (
      tester,
    ) async {
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(token: 't', baseUrl: server.baseUrl);
      addTearDown(client.dispose);

      var builds = 0;
      for (final sticker in [
        _sticker('del', name: 'Deleted One', image: null),
        _sticker('loc', name: 'Blocked Local', image: 'file:///tmp/a.png'),
      ]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
              settingsControllerProvider.overrideWith(_Settings.new),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: MessageSticker(
                  sticker: sticker,
                  imageBuilder: (_, _, _) {
                    builds++;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );

        expect(find.text('🏷️ ${sticker.name}'), findsOneWidget);
      }
      expect(builds, 0);
    });

    testWidgets(
      'honors reducedMotion setting and propagates disableAnimations to image',
      (tester) async {
        final server = AccordServer.fromBaseUrl('https://chat.example');
        final client = AccordClient(token: 't', baseUrl: server.baseUrl);
        addTearDown(client.dispose);

        bool? sawReducedMotion;
        bool? descendantDisableAnimations;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
              settingsControllerProvider.overrideWith(
                () => _Settings(reducedMotion: true),
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: MessageSticker(
                  sticker: _sticker(
                    'gif1',
                    image: '/cdn/emojis/s1/anim.gif',
                    format: 'gif',
                  ),
                  imageBuilder: (context, _, reduced) {
                    sawReducedMotion = reduced;
                    descendantDisableAnimations =
                        MediaQuery.disableAnimationsOf(context);
                    return const Text('gif-sticker');
                  },
                ),
              ),
            ),
          ),
        );

        expect(sawReducedMotion, isTrue);
        expect(descendantDisableAnimations, isTrue);
        expect(find.text('gif-sticker'), findsOneWidget);
      },
    );
  });

  group('showStickerPicker', () {
    testWidgets(
      'opens desktop popover with current space first, omits empty spaces from tabs, supports search, and returns picked sticker',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final server = AccordServer.fromBaseUrl('https://chat.example');
        final client = AccordClient(token: 't', baseUrl: server.baseUrl);
        addTearDown(client.dispose);

        AccordSticker? picked;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
              settingsControllerProvider.overrideWith(_Settings.new),
              spacesControllerProvider.overrideWithValue([
                AccordSpace(id: 's0', name: 'Other'),
                AccordSpace(id: 's_empty', name: 'Empty'),
                AccordSpace(id: 's1', name: 'Home'),
              ]),
              spaceStickersControllerProvider('', 's1').overrideWith(
                () => _Stickers([
                  _sticker('a', name: 'Party', tags: '🎉'),
                  _sticker('b', name: 'Wave', tags: '👋'),
                ]),
              ),
              spaceStickersControllerProvider(
                '',
                's0',
              ).overrideWith(() => _Stickers([_sticker('c', name: 'Other')])),
              spaceStickersControllerProvider(
                '',
                's_empty',
              ).overrideWith(() => _Stickers(const [])),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async => picked = await showStickerPicker(
                      context,
                      spaceId: 's1',
                      anchorRect: const Rect.fromLTWH(900, 720, 40, 40),
                      desktopLayoutOverride: true,
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await _settle(tester);

        expect(find.byKey(const Key('sticker-picker-popover')), findsOneWidget);
        expect(find.byKey(const Key('sticker-picker-sheet')), findsNothing);
        final tabs = tester
            .widgetList<Tab>(find.byType(Tab))
            .map((t) => t.text);
        expect(tabs, ['Home', 'Other']);

        await tester.enterText(find.byKey(const Key('sticker-search')), 'wave');
        await tester.pump();
        expect(find.byKey(const ValueKey('sticker-a')), findsNothing);
        expect(find.byKey(const ValueKey('sticker-b')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('sticker-b')));
        await _settle(tester);
        expect(picked?.id, 'b');
      },
    );

    testWidgets(
      'omits current space when it has no stickers and shows empty state when no spaces have stickers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final server = AccordServer.fromBaseUrl('https://chat.example');
        final client = AccordClient(token: 't', baseUrl: server.baseUrl);
        addTearDown(client.dispose);

        final container = ProviderContainer(
          overrides: [
            accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
            settingsControllerProvider.overrideWith(_Settings.new),
            spacesControllerProvider.overrideWithValue([
              AccordSpace(id: 's1', name: 'Home'),
              AccordSpace(id: 's2', name: 'Other'),
            ]),
            spaceStickersControllerProvider(
              '',
              's1',
            ).overrideWith(() => _Stickers(const [])),
            spaceStickersControllerProvider(
              '',
              's2',
            ).overrideWith(() => _Stickers([_sticker('st2', name: 'Cheers')])),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(body: StickerPickerPopover(spaceId: 's1')),
            ),
          ),
        );
        await tester.pump();

        expect(
          tester.widgetList<Tab>(find.byType(Tab)).map((t) => t.text),
          ['Other'],
        );

        container
            .read(spaceStickersControllerProvider('', 's2').notifier)
            .remove('st2');
        await tester.pump();

        expect(find.byType(Tab), findsNothing);
        expect(find.text('No stickers available.'), findsOneWidget);
      },
    );

    testWidgets(
      'opens responsive mobile bottom sheet and returns picked sticker',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final server = AccordServer.fromBaseUrl('https://chat.example');
        final client = AccordClient(token: 't', baseUrl: server.baseUrl);
        addTearDown(client.dispose);

        AccordSticker? picked;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
              settingsControllerProvider.overrideWith(_Settings.new),
              spacesControllerProvider.overrideWithValue([
                AccordSpace(id: 's1', name: 'Home'),
              ]),
              spaceStickersControllerProvider(
                '',
                's1',
              ).overrideWith(() => _Stickers([_sticker('m1', name: 'Mobile')])),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async => picked = await showStickerPicker(
                      context,
                      spaceId: 's1',
                      desktopLayoutOverride: false,
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await _settle(tester);

        expect(find.byKey(const Key('sticker-picker-sheet')), findsOneWidget);
        expect(find.byKey(const Key('sticker-picker-popover')), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const ValueKey('sticker-m1')));
        await _settle(tester);
        expect(picked?.id, 'm1');
      },
    );
  });

  group('StickerManagementDialog', () {
    testWidgets('renames and deletes stickers through StickersApi', (
      tester,
    ) async {
      final requests = <http.Request>[];
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((req) async {
          requests.add(req);
          if (req.method == 'PATCH') {
            return http.Response(
              jsonEncode({
                'data': {
                  'id': 'st1',
                  'space_id': 's1',
                  'name': 'Party Updated',
                  'image': '/cdn/emojis/s1/x.png',
                  'format': 'png',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.method == 'DELETE') {
            return http.Response(
              jsonEncode({'data': null}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(jsonEncode({'data': []}), 200);
        }),
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
            settingsControllerProvider.overrideWith(_Settings.new),
            spaceStickersControllerProvider(
              '',
              's1',
            ).overrideWith(() => _Stickers([_sticker('st1', name: 'Party')])),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const Scaffold(body: StickerManagementDialog(spaceId: 's1')),
          ),
        ),
      );

      expect(find.text('Party'), findsOneWidget);
      expect(find.text('1/60 · PNG, GIF or WebP.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rename-sticker-st1')));
      await _settle(tester);
      await tester.enterText(find.byType(TextField), 'Party Updated');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await _settle(tester);

      expect(find.text('Party Updated'), findsOneWidget);
      expect(requests.any((r) => r.method == 'PATCH'), isTrue);

      await tester.tap(find.byKey(const ValueKey('delete-sticker-st1')));
      await _settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await _settle(tester);

      expect(find.text('No stickers yet.'), findsOneWidget);
      expect(requests.any((r) => r.method == 'DELETE'), isTrue);
    });
  });

  group('composer sticker button visibility', () {
    testWidgets(
      'hides sticker button when no spaces have stickers and shows it when any space has stickers',
      (tester) async {
        final server = AccordServer.fromBaseUrl('https://chat.example');
        final client = AccordClient(
          token: 't',
          baseUrl: server.baseUrl,
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({'data': []}),
              200,
              headers: {'content-type': 'application/json'},
            ),
          ),
        );
        addTearDown(client.dispose);

        final home = AccordSpace(
          id: 's1',
          name: 'Home',
          ownerId: 'u',
          roles: [
            AccordRole(
              id: 'everyone',
              name: '@everyone',
              position: 0,
              permissions: [AccordPermission.sendMessages],
            ),
          ],
        );
        final other = AccordSpace(id: 's2', name: 'Other');
        final channel = AccordChannel(
          id: 'c1',
          spaceId: 's1',
          name: 'general',
          type: 'text',
        );

        final container = ProviderContainer(
          overrides: [
            accordAuthProvider.overrideWithValue(_loggedIn(client, server)),
            settingsControllerProvider.overrideWith(_Settings.new),
            spacesControllerProvider.overrideWithValue([home, other]),
            accordMembersControllerProvider('', 's1').overrideWithValue({
              'u': AccordMember(userId: 'u', spaceId: 's1'),
            }),
            spaceStickersControllerProvider(
              '',
              's1',
            ).overrideWith(() => _Stickers(const [])),
            spaceStickersControllerProvider(
              '',
              's2',
            ).overrideWith(() => _Stickers(const [])),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: Scaffold(
                body: MessagePane(
                  channel: channel,
                  channelId: 'c1',
                  spaceId: 's1',
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        expect(find.byKey(const Key('sticker-pick')), findsNothing);

        // Adding a sticker in another space makes the sticker button appear.
        container
            .read(spaceStickersControllerProvider('', 's2').notifier)
            .upsert(_sticker('st2', name: 'Cheers'));
        await tester.pump();
        expect(find.byKey(const Key('sticker-pick')), findsOneWidget);

        // Removing the last sticker hides the sticker button again.
        container
            .read(spaceStickersControllerProvider('', 's2').notifier)
            .remove('st2');
        await tester.pump();
        expect(find.byKey(const Key('sticker-pick')), findsNothing);
      },
    );
  });
}
