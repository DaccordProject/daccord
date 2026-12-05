import 'dart:io';

import 'package:bonfire/features/server/utils/server_uri.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ServerUri.extractDeepLinkFromArgs', () {
    test('extracts a daccord:// invite link from CLI args', () {
      final uri = ServerUri.extractDeepLinkFromArgs([
        '--verbose',
        'daccord://invite/XX756g4H@chat.daccord.gg',
      ]);
      expect(
        uri,
        Uri.parse('daccord://invite/XX756g4H@chat.daccord.gg'),
      );
    });

    test('extracts a universal open link from CLI args', () {
      final uri = ServerUri.extractDeepLinkFromArgs([
        ' https://www.daccord.gg/open/connect/chat.daccord.gg/general ',
      ]);
      expect(
        uri,
        Uri.parse('https://www.daccord.gg/open/connect/chat.daccord.gg/general'),
      );
    });

    test('returns null when no argument is a supported deep link', () {
      expect(ServerUri.extractDeepLinkFromArgs(const []), isNull);
      expect(
        ServerUri.extractDeepLinkFromArgs(['', '--flag', 'https://example.com']),
        isNull,
      );
    });
  });

  group('desktop single-instance deep-link runners', () {
    test('Linux runner forwards command lines to the primary instance', () {
      final src = File('linux/my_application.cc').readAsStringSync();
      expect(src, contains('G_APPLICATION_HANDLES_COMMAND_LINE'));
      expect(src, contains('gtk_application_get_windows'));
      expect(src, contains('gtk_window_present'));
      expect(src, contains('DACCORD_MULTI_INSTANCE'));
      expect(src, contains('FLATPAK_ID'));
    });

    test('Windows runner forwards app links to an existing window', () {
      final src = File('windows/runner/main.cpp').readAsStringSync();
      expect(src, contains('app_links/app_links_plugin_c_api.h'));
      expect(src, contains('SendAppLink('));
      expect(src, contains('SendAppLinkToInstance(L"Daccord")'));
      expect(src, contains('DACCORD_MULTI_INSTANCE'));
    });

    test('multi-instance and render test harnesses opt into multi-instance', () {
      final multiInstance =
          File('multi_instance/support/app_instance.dart').readAsStringSync();
      final renderCheck = File('dist/verify-linux-render.sh').readAsStringSync();
      expect(multiInstance, contains('DACCORD_MULTI_INSTANCE'));
      expect(renderCheck, contains('DACCORD_MULTI_INSTANCE=1'));
    });
  });
}
