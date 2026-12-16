// Repeatable local latency and false-flag smoke test. No chat server is used.
import 'dart:convert';
import 'dart:io';

import 'package:bonfire/features/e2em/models/e2em_policy.dart';
import 'package:bonfire/features/e2em/models/e2em_preferences.dart';
import 'package:e2em_local/e2em.dart';

const samples = [
  'Hello there!',
  'See you at six.',
  'Thanks for the update.',
  'Did you catch the game last night?',
  'Could you help me with this?',
  'I put the keys on the table.',
  'The train is running late.',
  'Can we meet tomorrow instead?',
  'That sounds like a good plan.',
  'Happy birthday!',
  'Well played, everyone.',
  'I will send the notes after lunch.',
  'Are we still on for Friday?',
  'Where should we meet?',
  'Please save me a seat.',
  'Good morning!',
  'That was a great film.',
  'My keyboard is acting up.',
  'The package arrived safely.',
  'Have a nice weekend.',
];

Future<void> main() async {
  final client = await Client.connect(app: 'daccord');
  try {
    const preferences = E2emPreferences(enabled: true);
    final policy = composeE2emPolicy(personal: preferences);
    await client.validatePolicy(policy);
    final times = <int>[];
    final outcomes = <String, int>{};
    String? model;
    String? runtime;
    Future<int> assess(String text, {bool warmup = false}) async {
      final request = messageRequest(text, policies: preferences.categories)
        ..['policy'] = policy;
      final watch = Stopwatch()..start();
      final report = await client.assess(request);
      watch.stop();
      if (!report.appliesTo(request) ||
          report.status != 'assessed' ||
          report.unevaluated.isNotEmpty) {
        throw StateError('Incomplete assessment (${report.status}).');
      }
      final versions = report.value['versions'] as Map;
      model ??= versions['model'] as String;
      runtime ??= versions['runtime'] as String;
      if (model == 'none' ||
          model == '' ||
          versions['model'] != model ||
          versions['runtime'] != runtime) {
        throw StateError('Missing or changed runtime/model identity.');
      }
      if (!warmup) {
        outcomes.update(report.action, (count) => count + 1, ifAbsent: () => 1);
      }
      return watch.elapsedMicroseconds;
    }

    final first = await assess('Checking the connection.', warmup: true);
    for (final sample in samples) {
      times.add(await assess(sample));
    }
    times.sort();
    double percentile(double p) => times[(p * times.length).ceil() - 1] / 1000;
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'fixture': 'daccord-benign-en-v1',
        'os': Platform.operatingSystem,
        'runtime': runtime,
        'model': model,
        'policy_version': policy['version'],
        'categories': preferences.categories,
        'samples': times.length,
        'actions': outcomes,
        'first_ms': first / 1000,
        'p50_ms': percentile(0.5),
        'p95_ms': percentile(0.95),
      }),
    );
  } finally {
    client.close();
  }
}
