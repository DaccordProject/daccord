// Run explicitly with flutter test tool/e2em_live_test.dart.
// Only the local E2EM connection is real. AccordKit uses an in-memory server.
import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/e2em/models/e2em_policy.dart';
import 'package:bonfire/features/e2em/models/e2em_preferences.dart';
import 'package:bonfire/features/e2em/services/e2em_runtime_desktop.dart';
import 'package:bonfire/features/e2em/services/e2em_send_guard.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/features/messaging/e2ee_test_server.dart';

void main() {
  test(
    'desktop E2EM gates private messages, edits and captions before upload',
    () async {
      final runtime = DesktopE2emRuntime();
      addTearDown(runtime.close);
      final h = Harness();
      addTearDown(h.close);
      await h.setup();
      final messages = h.client('alice').messages;
      var selected = const E2emPreferences(
        enabled: true,
        categories: ['pii.email'],
      );
      final status = await runtime.check(composeE2emPolicy(personal: selected));
      expect(status.ready, isTrue, reason: status.message);
      const flagged = 'Contact me at test@example.com';
      var confirm = false;
      var prompts = 0;
      messages.sendGuard = E2emSendGuard(
        runtime: runtime,
        preferences: () => selected,
        isSessionCurrent: () => true,
        confirmWarning: (text, categories) async {
          expect(text, flagged);
          expect(categories, contains('pii.email'));
          prompts++;
          return confirm;
        },
      ).call;

      final ordinary = await messages.create('chat', {
        'content': 'Hello there',
      });
      expect(ordinary.ok, isTrue);
      expect(h.wireContent, startsWith(PrivateChatEncryption.prefix));
      expect(prompts, 0);
      final before = h.server.paths.length;
      for (final result in [
        await messages.create('chat', {'content': flagged}),
        await messages.edit('chat', 'message', {'content': flagged}),
        await messages.createWithAttachments(
          'chat',
          {'content': flagged},
          [
            {
              'filename': 'sample.txt',
              'content': [65],
            },
          ],
        ),
      ]) {
        expect(result.error?.code, 'e2em_held');
      }
      expect(prompts, 3);
      expect(h.server.paths, hasLength(before));

      confirm = true;
      expect(
        (await messages.edit('chat', 'message', {'content': flagged})).ok,
        isTrue,
      );
      expect(prompts, 4);
      expect(h.server.messageAttempts, 2);
      expect(h.wireContent, isNot(contains(flagged)));
      expect(
        (await h.e('bob').decrypt(h.wire(h.wireContent!))).content,
        flagged,
      );

      selected = selected.copyWith(response: E2emResponse.review);
      final strict = await messages.create('chat', {'content': flagged});
      expect(strict.error?.code, 'e2em_held');
      final beforePublic = h.server.paths.length;
      final title = await messages.create('public', {'title': flagged});
      final poll = await h.client('alice').polls.create('public', {
        'question': 'Which contact?',
        'answers': [
          {'text': 'Office'},
          {'text': flagged},
        ],
      });
      expect(title.error?.code, 'e2em_held');
      expect(poll.error?.code, 'e2em_held');
      expect(h.server.paths, hasLength(beforePublic));
      expect(prompts, 4);
      expect(h.server.messageAttempts, 2);
    },
  );
}
