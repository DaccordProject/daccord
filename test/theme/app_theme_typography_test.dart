import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('app theme typography font fallback', () {
    for (final platform in TargetPlatform.values) {
      test(
        '${platform.name} sets a primary text fontFamily before kEmojiFontFallback',
        () {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);

          for (final preset in AppThemePreset.values) {
            final textTheme = buildAppTheme(preset).textTheme;
            final slots = <String, TextStyle?>{
              'displayLarge': textTheme.displayLarge,
              'displayMedium': textTheme.displayMedium,
              'displaySmall': textTheme.displaySmall,
              'titleLarge': textTheme.titleLarge,
              'titleMedium': textTheme.titleMedium,
              'titleSmall': textTheme.titleSmall,
              'headlineLarge': textTheme.headlineLarge,
              'headlineMedium': textTheme.headlineMedium,
              'headlineSmall': textTheme.headlineSmall,
              'labelLarge': textTheme.labelLarge,
              'labelMedium': textTheme.labelMedium,
              'labelSmall': textTheme.labelSmall,
              'bodyLarge': textTheme.bodyLarge,
              'bodyMedium': textTheme.bodyMedium,
              'bodySmall': textTheme.bodySmall,
            };

            for (final MapEntry(:key, value: style) in slots.entries) {
              expect(
                style,
                isNotNull,
                reason: '${platform.name}/${preset.name}.$key must be defined',
              );
              expect(
                style!.fontFamily,
                isNotNull,
                reason:
                    '${platform.name}/${preset.name}.$key must keep a primary '
                    'fontFamily so kEmojiFontFallback is not tried first',
              );
              expect(
                kEmojiFontFallback,
                isNot(contains(style.fontFamily)),
                reason:
                    '${platform.name}/${preset.name}.$key primary fontFamily '
                    'must be a text font, not an emoji font',
              );
              final fallback = style.fontFamilyFallback ?? const <String>[];
              for (final emojiFont in kEmojiFontFallback) {
                expect(
                  fallback,
                  contains(emojiFont),
                  reason:
                      '${platform.name}/${preset.name}.$key should retain '
                      '$emojiFont in fontFamilyFallback',
                );
              }
              if (platform == TargetPlatform.linux) {
                final notoSansIndex = fallback.indexOf('Noto Sans');
                final sansIndex = fallback.indexOf('sans-serif');
                final firstEmojiIndex = fallback.indexOf(
                  kEmojiFontFallback.first,
                );
                final lastEmojiIndex = fallback.indexOf(
                  kEmojiFontFallback.last,
                );
                final dejavuIndex = fallback.indexOf('DejaVu Sans');
                expect(
                  notoSansIndex,
                  greaterThanOrEqualTo(0),
                  reason: 'Linux fallback should include Noto Sans',
                );
                expect(
                  sansIndex,
                  greaterThanOrEqualTo(0),
                  reason: 'Linux fallback should include sans-serif',
                );
                expect(
                  sansIndex,
                  lessThan(firstEmojiIndex),
                  reason:
                      'Linux primary text fallbacks must come before emoji '
                      'fallbacks so ASCII digits and spaces stay normal',
                );
                expect(
                  dejavuIndex,
                  greaterThan(lastEmojiIndex),
                  reason:
                      'DejaVu Sans must come after kEmojiFontFallback so its '
                      'monochrome emoji outlines do not shadow Noto Color Emoji',
                );
              }
            }
          }
        },
      );
    }
  });
}
