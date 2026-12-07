import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/views/profile_extras.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/user/views/accord_profile_edit.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Settings extends SettingsController {
  _Settings(this.initial);
  final AccordSettings initial;

  @override
  AccordSettings build() => initial;

  @override
  void setStreamerMode(bool enabled) {
    state = state.copyWith(streamerMode: enabled);
  }
}

void main() {
  group('profile theme contrast', () {
    test('profileColor masks to opaque RGB', () {
      expect(profileColor(0x5865F2), const Color(0xFF5865F2));
      expect(profileColor(0x000000), const Color(0xFF000000));
      expect(profileColor(0xFFFFFF), const Color(0xFFFFFFFF));
    });

    test('profileOnColor guarantees WCAG AA contrast on every swatch', () {
      const testColors = [
        ...profileThemePalette,
        0x000000,
        0xFFFFFF,
        0x777777,
        0x808080,
      ];
      for (final rgb in testColors) {
        final bg = profileColor(rgb);
        final fg = profileOnColor(bg);
        expect(
          profileContrastRatio(fg, bg),
          greaterThanOrEqualTo(kMinProfileContrast),
          reason: '0x${rgb.toRadixString(16)} failed WCAG AA',
        );
      }
      // Bright yellow gets black ink; dark charcoal gets white ink.
      expect(profileOnColor(profileColor(0xFEE75C)), Colors.black);
      expect(profileOnColor(profileColor(0x2C2F33)), Colors.white);
    });

    test('ProfileCardTheme maintains >= 4.5:1 text contrast in both '
        'light and dark themes across all palette colours and extremes', () {
      const colours = [...profileThemePalette, 0x000000, 0xFFFFFF];
      for (final preset in const [AppThemePreset.dark, AppThemePreset.light]) {
        final palette = paletteFor(preset);
        final brightness = preset == AppThemePreset.light
            ? Brightness.light
            : Brightness.dark;
        for (final primary in colours) {
          final resolved = ProfileCardTheme.resolve(
            extras: AccordProfileExtras(
              userId: 'u1',
              themePrimary: primary,
              themeAccent: 0x5865F2,
            ),
            baseSurface: palette.foreground,
            brightness: brightness,
            colors: palette,
          );
          expect(resolved.hasTheme, isTrue);
          expect(
            profileContrastRatio(resolved.foreground, resolved.surface),
            greaterThanOrEqualTo(kMinProfileContrast),
            reason:
                '${preset.name} foreground on 0x${primary.toRadixString(16)}',
          );
          expect(
            profileContrastRatio(resolved.mutedForeground, resolved.surface),
            greaterThanOrEqualTo(kMinProfileContrast),
            reason: '${preset.name} muted on 0x${primary.toRadixString(16)}',
          );
        }
      }
    });

    test('ensureReadableNameColor adjusts low-contrast role colours', () {
      const darkSurface = Color(0xFF202225);
      const lightSurface = Color(0xFFF4F4F7);

      final darkBlueOnDark = ensureReadableNameColor(
        const Color(0xFF101830),
        darkSurface,
      )!;
      expect(
        profileContrastRatio(darkBlueOnDark, darkSurface),
        greaterThanOrEqualTo(kMinProfileContrast),
      );

      final yellowOnLight = ensureReadableNameColor(
        const Color(0xFFFEE75C),
        lightSurface,
      )!;
      expect(
        profileContrastRatio(yellowOnLight, lightSurface),
        greaterThanOrEqualTo(kMinProfileContrast),
      );

      expect(ensureReadableNameColor(null, darkSurface), isNull);
    });
  });

  group('profile card widgets', () {
    late List<http.Request> requests;

    Widget host({
      bool streamer = false,
      bool isSelf = false,
      AppThemePreset preset = AppThemePreset.dark,
      int? themePrimary = 0xEB459E,
      int? themeAccent = 0x5865F2,
    }) {
      requests = [];
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((request) async {
          requests.add(request);
          final body = request.method == 'GET'
              ? {
                  'data': {
                    'user_id': 'u2',
                    'pronouns': 'she/her',
                    'theme_primary': themePrimary,
                    'theme_accent': themeAccent,
                    'note': 'Old friend',
                  },
                }
              : {'data': {}};
          return http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      return ProviderScope(
        overrides: [
          accordAuthProvider.overrideWithValue(
            AccordAuthLoggedIn(
              client: client,
              session: AccordSession(
                server: server,
                token: 't',
                userId: 'u1',
                username: 'me',
              ),
            ),
          ),
          settingsControllerProvider.overrideWith(
            () => _Settings(AccordSettings(streamerMode: streamer)),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(preset),
          home: Scaffold(
            body: Column(
              children: [
                const StreamerModeBar(),
                const ProfileThemeBand(serverKey: '', userId: 'u2'),
                ProfileExtrasSection(
                  serverKey: '',
                  userId: 'u2',
                  isSelf: isSelf,
                  bio: 'Loves synths',
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('shows pronouns, about me, theme and saves the private note', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(find.text('she/her'), findsOneWidget);
      expect(find.text('Loves synths'), findsOneWidget);
      expect(find.byKey(const Key('profile-theme-band')), findsOneWidget);
      expect(find.text('Old friend'), findsOneWidget);
      expect(find.byKey(const Key('streamer-mode-bar')), findsNothing);

      await tester.enterText(find.byKey(const Key('profile-note')), 'Bassist');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final put = requests.lastWhere((r) => r.method == 'PUT');
      expect(put.url.path, endsWith('/users/@me/notes/u2'));
      expect(jsonDecode(put.body), {'note': 'Bassist'});
    });

    testWidgets('renders with readable contrast in light theme', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          preset: AppThemePreset.light,
          themePrimary: 0xFEE75C,
          themeAccent: 0x2C2F33,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('she/her'), findsOneWidget);
      expect(find.byKey(const Key('profile-theme-band')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('streamer mode hides the note and bar turns it off on tap', (
      tester,
    ) async {
      await tester.pumpWidget(host(streamer: true));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-note')), findsNothing);
      expect(find.text('she/her'), findsOneWidget);
      expect(find.byKey(const Key('streamer-mode-bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('streamer-mode-bar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('streamer-mode-bar')), findsNothing);
      expect(find.byKey(const Key('profile-note')), findsOneWidget);
    });

    testWidgets('no note field on our own card', (tester) async {
      await tester.pumpWidget(host(isSelf: true));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-note')), findsNothing);
    });

    testWidgets('StreamerModeBar lays out cleanly on narrow mobile and wide '
        'desktop viewports', (tester) async {
      for (final size in const [Size(360, 640), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(host(streamer: true));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('streamer-mode-bar')), findsOneWidget);
        expect(find.text('Turn off'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('profile editor', () {
    testWidgets('loads and saves pronouns and theme colours without overflow '
        'on mobile and desktop', (tester) async {
      final requests = <http.Request>[];
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.method == 'GET' && request.url.path.endsWith('/@me')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'id': 'u1',
                  'username': 'me',
                  'display_name': 'Me',
                  'bio': 'Hello',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/@me/profile')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'user_id': 'u1',
                  'pronouns': 'they/them',
                  'theme_primary': 0x5865F2,
                  'theme_accent': 0xFEE75C,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'PATCH' && request.url.path.endsWith('/@me')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'id': 'u1',
                  'username': 'me',
                  'display_name': 'Me',
                  'bio': 'Hello',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'data': {
                'user_id': 'u1',
                'pronouns': 'she/they',
                'theme_primary': 0x5865F2,
                'theme_accent': 0xFEE75C,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);

      for (final size in const [Size(380, 660), Size(1280, 860)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(
                AccordAuthLoggedIn(
                  client: client,
                  session: AccordSession(
                    server: server,
                    token: 't',
                    userId: 'u1',
                    username: 'me',
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.light),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => showAccordProfileEdit(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final pronounsField = find.byKey(const Key('profile-pronouns'));
        await tester.ensureVisible(pronounsField);
        await tester.pumpAndSettle();
        expect(pronounsField, findsOneWidget);
        expect(find.byKey(const Key('profile-theme-preview')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.enterText(pronounsField, 'she/they');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        final profilePatch = requests.lastWhere(
          (r) =>
              r.method == 'PATCH' && r.url.path.endsWith('/users/@me/profile'),
        );
        expect(jsonDecode(profilePatch.body), {
          'pronouns': 'she/they',
          'theme_primary': 0x5865F2,
          'theme_accent': 0xFEE75C,
        });
      }
    });
  });
}
