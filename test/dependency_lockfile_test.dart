import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release workflows use the FVM SDK and enforce the app lock', () {
    final pin = jsonDecode(File('.fvmrc').readAsStringSync())['flutter'];
    for (final job in [
      'ci',
      'release',
      'web-deploy',
      'ios-ipa',
      'ios-simulator',
    ]) {
      final yaml = File('.github/workflows/$job.yml').readAsStringSync();
      expect(yaml, contains('FLUTTER_VERSION: $pin\n'), reason: job);
      expect(yaml, contains('FLUTTER_CHANNEL: stable'), reason: job);
      expect(yaml, contains('flutter pub get --enforce-lockfile'), reason: job);
    }
    for (final platform in ['ios', 'macos']) {
      expect(
        File('$platform/Podfile.lock').readAsStringSync(),
        contains('SPEC CHECKSUMS:'),
      );
    }
  });

  test('both Android wrappers verify the same Gradle distribution', () {
    String? firstDigest;
    for (final dir in ['android', 'packages/livekit_client/android']) {
      final properties = File(
        '$dir/gradle/wrapper/gradle-wrapper.properties',
      ).readAsStringSync();
      final digest = RegExp(
        r'^distributionSha256Sum=([a-f0-9]{64})$',
        multiLine: true,
      ).firstMatch(properties)?.group(1);
      expect(digest, isNotNull, reason: dir);
      firstDigest ??= digest;
      expect(digest, firstDigest);
      expect(properties, contains('gradle-9.9.4-bin.zip'));
    }
  });

  test('the resolved dependency lock does not restore removed networking', () {
    final lock = File('pubspec.lock');
    expect(lock.existsSync(), isTrue);
    // CLAUDE.md: firebridge is gone and must not come back through a
    // transitive dependency or a reverted pubspec edit.
    expect(
      lock.readAsStringSync().toLowerCase(),
      isNot(contains('firebridge')),
    );
  });

  test('stale macOS swiftpm locks are not tracked', () {
    for (final path in [
      'macos/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved',
      'macos/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved',
    ]) {
      expect(
        File(path).existsSync(),
        isFalse,
        reason: '$path is stale because macOS uses only a local Swift package',
      );
    }
  });
}
