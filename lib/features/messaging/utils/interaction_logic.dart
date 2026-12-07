/// Pure helpers for slash commands and message components, kept out of the
/// widgets so they can be unit-tested.
library;

import 'package:accordkit/accordkit.dart';

/// Message flag: only the member who used the command sees the message.
const int messageFlagEphemeral = accordMessageFlagEphemeral;

/// Message flag: the application is still preparing its answer.
const int messageFlagLoading = accordMessageFlagLoading;

bool isEphemeralMessage(AccordMessage message) => message.isEphemeral;

bool isLoadingMessage(AccordMessage message) => message.isLoading;

/// How long an application has to acknowledge before the interaction counts
/// as failed.
const Duration interactionTimeout = Duration(seconds: 5);

/// The command name being typed when [text] is `/` followed by a name and
/// nothing else yet (`/pl` → `pl`); null otherwise.
String? slashQuery(String text) {
  if (!text.startsWith('/')) return null;
  final rest = text.substring(1);
  if (rest.contains(RegExp(r'\s'))) return null;
  return rest.toLowerCase();
}

/// The commands matching [query]: names starting with it first, then (from
/// two letters on) names containing it, each group in the order given; at
/// most [limit].
List<AccordCommand> matchCommands(
  Iterable<AccordCommand> commands,
  String query, {
  int limit = 8,
}) {
  final q = query.toLowerCase();
  final starts = <AccordCommand>[];
  final contains = <AccordCommand>[];
  for (final command in commands) {
    final name = command.name.toLowerCase();
    if (name.startsWith(q)) {
      starts.add(command);
    } else if (q.length >= 2 && name.contains(q)) {
      contains.add(command);
    }
  }
  return [...starts, ...contains].take(limit).toList();
}

/// A typed `/name rest of the line`, resolved without the options form: the
/// command [name] matches exactly and either takes no option or [rest] fills
/// its first option, a text one, and no other is required. Null when the
/// form is needed (or nothing matches).
({AccordCommand command, List<Map<String, dynamic>> options})?
parseQuickCommand(String text, Iterable<AccordCommand> commands) {
  final match = RegExp(r'^/(\S+)(?:\s+([\s\S]*))?$').firstMatch(text.trim());
  if (match == null) return null;
  final name = match.group(1)!.toLowerCase();
  final rest = (match.group(2) ?? '').trim();
  final candidates = commands
      .where((c) => c.name.toLowerCase() == name)
      .toList();
  if (candidates.length != 1) return null;
  final command = candidates.single;
  final options = command.options;
  if (rest.isEmpty) {
    if (options.any((o) => o.required)) return null;
    return (command: command, options: const []);
  }
  if (options.isEmpty ||
      options.first.type != 'string' ||
      options.first.choices.isNotEmpty ||
      options.skip(1).any((o) => o.required)) {
    return null;
  }
  return (
    command: command,
    options: [
      {'name': options.first.name, 'value': rest},
    ],
  );
}

/// [raw] (what was typed or picked for [option]) as the value to send, or
/// the reason it can't be. An empty optional value is `(value: null)`.
({Object? value, String? error}) optionValue(
  AccordCommandOption option,
  Object? raw,
) {
  if (raw == null || (raw is String && raw.trim().isEmpty)) {
    return option.required
        ? (value: null, error: '${option.name} is required')
        : (value: null, error: null);
  }
  if (option.choices.isNotEmpty) {
    final allowed = option.choices.any((c) => c.value == raw);
    return allowed
        ? (value: raw, error: null)
        : (value: null, error: 'Pick one of the choices for ${option.name}');
  }
  switch (option.type) {
    case 'integer':
      final number = raw is int ? raw : int.tryParse('$raw'.trim());
      if (number == null) {
        return (value: null, error: '${option.name} must be a whole number');
      }
      return _inRange(option, number);
    case 'number':
      final number = raw is num ? raw : num.tryParse('$raw'.trim());
      if (number == null) {
        return (value: null, error: '${option.name} must be a number');
      }
      return _inRange(option, number);
    case 'boolean':
      if (raw is bool) return (value: raw, error: null);
      return (value: null, error: '${option.name} must be on or off');
    case 'string':
      final text = '$raw'.trim();
      if (option.minLength != null && text.length < option.minLength!) {
        return (
          value: null,
          error: '${option.name} needs at least ${option.minLength} characters',
        );
      }
      if (option.maxLength != null && text.length > option.maxLength!) {
        return (
          value: null,
          error: '${option.name} takes at most ${option.maxLength} characters',
        );
      }
      return (value: text, error: null);
    default: // user, channel, role: an id picked from a list
      return (value: '$raw', error: null);
  }
}

({Object? value, String? error}) _inRange(
  AccordCommandOption option,
  num number,
) {
  if ((option.minValue != null && number < option.minValue!) ||
      (option.maxValue != null && number > option.maxValue!)) {
    final min = option.minValue;
    final max = option.maxValue;
    final range = min != null && max != null
        ? 'between $min and $max'
        : min != null
        ? 'at least $min'
        : 'at most $max';
    return (value: null, error: '${option.name} must be $range');
  }
  return (value: number, error: null);
}

/// The `{name, value}` options to send for a filled-in form, or the first
/// problem with it.
({List<Map<String, dynamic>> options, String? error}) collectOptions(
  AccordCommand command,
  Map<String, Object?> raw,
) {
  final options = <Map<String, dynamic>>[];
  for (final option in command.options) {
    final checked = optionValue(option, raw[option.name]);
    if (checked.error != null) return (options: const [], error: checked.error);
    if (checked.value != null) {
      options.add({'name': option.name, 'value': checked.value});
    }
  }
  return (options: options, error: null);
}

/// The rows of components in a message's `components` JSON. Anything
/// malformed is skipped rather than failing the message.
List<List<AccordMessageComponent>> parseComponents(Object? raw) =>
    parseAccordComponents(raw);
