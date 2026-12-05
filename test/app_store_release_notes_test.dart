import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temporary;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('daccord-release-notes-');
    Directory('${temporary.path}/dist').createSync();
    File(
      'dist/app-store-release-notes.sh',
    ).copySync('${temporary.path}/dist/app-store-release-notes.sh');
    File(
      '${temporary.path}/pubspec.yaml',
    ).writeAsStringSync('name: release_notes_test\nversion: 1.2.3+4\n');
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  Future<ProcessResult> runScript(String override, {String tag = 'v1.2.3'}) {
    File(
      '${temporary.path}/dist/release-notes.txt',
    ).writeAsStringSync(override);
    return Process.run(
      'bash',
      ['dist/app-store-release-notes.sh'],
      workingDirectory: temporary.path,
      environment: {
        ...Platform.environment,
        'GITHUB_REF_TYPE': 'tag',
        'GITHUB_REF_NAME': tag,
      },
    );
  }

  test(
    'accepts handwritten notes only for the current version and tag',
    () async {
      final result = await runScript(
        '# Release version: 1.2.3\n• Current release copy.\n',
      );

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(result.stdout, contains('Using hand-written notes'));
      expect(
        File(
          '${temporary.path}/fastlane/metadata/ios/en-US/release_notes.txt',
        ).readAsStringSync(),
        '• Current release copy.\n',
      );
    },
  );

  test('rejects an override for an old app version', () async {
    final result = await runScript('# Release version: 1.2.2\n• Stale copy.\n');

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('pubspec.yaml is 1.2.3'));
  });

  test('rejects an override that does not match the release tag', () async {
    final result = await runScript(
      '# Release version: 1.2.3\n• Wrong tag copy.\n',
      tag: 'v1.2.4',
    );

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('release tag is v1.2.4'));
  });

  test(
    'rejects handwritten notes without an explicit version marker',
    () async {
      final result = await runScript('• Unversioned copy.\n');

      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains("no '# Release version: x.y.z' marker"));
    },
  );

  test(
    'derives notes from commits when the override is comment-only',
    () async {
      final result = await runScript(
        '# Optional override; comment-only means derive from commits.\n',
      );

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(result.stdout, contains('no content after comments'));
    },
  );

  test('the rolling web-latest tag never bounds the derived notes', () async {
    Future<void> git(List<String> args) async {
      final result = await Process.run('git', [
        '-c',
        'user.name=Test',
        '-c',
        'user.email=test@example.invalid',
        '-c',
        'commit.gpgsign=false',
        '-c',
        'tag.gpgsign=false',
        ...args,
      ], workingDirectory: temporary.path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }

    await git(['init', '-q']);
    await git(['commit', '-q', '--allow-empty', '-m', 'fix: older release']);
    await git(['tag', 'v1.2.2']);
    await git(['commit', '-q', '--allow-empty', '-m', 'feat: embed a space']);
    // A master-only web deploy (dist/publish-web-channel.sh) tags this commit.
    await git(['tag', 'web-latest']);
    await git(['commit', '-q', '--allow-empty', '-m', 'chore: bump to 1.2.3']);
    await git(['tag', 'v1.2.3']);

    final result = await runScript('# derive from commits\n');

    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('Release notes range: v1.2.2..HEAD'));
    expect(
      File(
        '${temporary.path}/fastlane/metadata/ios/en-US/release_notes.txt',
      ).readAsStringSync(),
      contains('Embed a space'),
    );
  });

  test('the committed override does not fail store validation', () async {
    // Regression guard for #377: every release from 0.2.14 to 0.2.21
    // overwrote dist/release-notes.txt with hand-written copy and never
    // reset it, so the next version bump failed store validation with a
    // stale "# Release version:" marker. This runs the real script
    // against the actual committed pubspec.yaml/dist/release-notes.txt
    // pair, tagged at the current app version, on every PR — unlike the
    // script itself, which only runs during a tagged release — so a
    // forgotten reset fails fast instead of at release time.
    //
    // This intentionally permits a valid, current-version hand-written
    // override (the workflow docs/app-store-deploy.md documents): only a
    // stale or malformed override fails here, matching what
    // app-store-release-notes.sh itself accepts.
    File(
      '${temporary.path}/pubspec.yaml',
    ).writeAsStringSync(File('pubspec.yaml').readAsStringSync());
    File(
      '${temporary.path}/dist/release-notes.txt',
    ).writeAsStringSync(File('dist/release-notes.txt').readAsStringSync());

    final appVersion = RegExp(
      r'^version:\s*([^+\s]+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!;

    final result = await Process.run(
      'bash',
      ['dist/app-store-release-notes.sh'],
      workingDirectory: temporary.path,
      environment: {
        ...Platform.environment,
        'GITHUB_REF_TYPE': 'tag',
        'GITHUB_REF_NAME': 'v$appVersion',
      },
    );

    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
}
