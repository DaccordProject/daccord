/// Pure helpers for scheduled events, kept out of the widgets so they can be
/// unit-tested.
library;

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/permissions.dart';

/// Whether [event] still belongs in the open events list (coming up or live).
bool eventIsOpen(AccordScheduledEvent event) =>
    event.status == 'scheduled' || event.status == 'active';

/// Whether a channel of [type] can host a voice/stage scheduled event.
bool isEventHostChannelType(String type) => type == 'voice' || type == 'stage';

/// Whether [perms] allows creating, editing, starting, ending, cancelling, or
/// deleting space scheduled events (`manage_events`, `manage_space`, or
/// `administrator`).
bool canManageSpaceEvents(Set<String> perms) =>
    accordHasPermission(perms, AccordPermission.manageEvents) ||
    accordHasPermission(perms, AccordPermission.manageSpace);

/// Events under way first, then upcoming events soonest first; completed and
/// canceled events are dropped.
List<AccordScheduledEvent> sortEvents(Iterable<AccordScheduledEvent> events) =>
    events.where(eventIsOpen).toList()..sort((a, b) {
      if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
      return a.startTime.compareTo(b.startTime);
    });

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _two(int n) => n.toString().padLeft(2, '0');

/// `20:30`, in local time.
String eventClock(DateTime time) {
  final local = time.toLocal();
  return '${_two(local.hour)}:${_two(local.minute)}';
}

/// When an event happens, for its card: `Live now`, `Today at 20:30`,
/// `Tomorrow at 20:30`, `Sat 1 Nov at 20:30` (local time, relative to [now]).
String eventWhenLabel(AccordScheduledEvent event, DateTime now) {
  if (event.isActive) return 'Live now';
  final start = event.start?.toLocal();
  if (start == null) return '';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(start.year, start.month, start.day);
  final days = day.difference(today).inDays;
  final clock = eventClock(start);
  if (days == 0) return 'Today at $clock';
  if (days == 1) return 'Tomorrow at $clock';
  return '${_weekdays[start.weekday - 1]} ${start.day} '
      '${_months[start.month - 1]} at $clock';
}

/// The REST request body for creating or updating an event.
Map<String, dynamic> eventPayload({
  required String name,
  required String description,
  required bool voice,
  String? channelId,
  String? location,
  required DateTime start,
  DateTime? end,
}) => {
  'name': name.trim(),
  'description': description.trim(),
  'entity_type': voice ? 'voice' : 'external',
  if (voice) 'channel_id': channelId,
  if (!voice) 'location': location?.trim(),
  'start_time': start.toUtc().toIso8601String(),
  if (end != null) 'end_time': end.toUtc().toIso8601String(),
};

/// Validates an event editor form, returning a user-facing error or `null`
/// (mirrors the server's rules).
String? eventFormError({
  required String name,
  required bool voice,
  String? channelId,
  String? location,
  required DateTime start,
  DateTime? end,
  required DateTime now,
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed.length > 100) {
    return 'Give the event a name (up to 100 characters).';
  }
  if (voice && (channelId == null || channelId.isEmpty)) {
    return 'Pick the voice or stage channel it happens in.';
  }
  if (!voice && (location == null || location.trim().isEmpty)) {
    return 'Say where it happens.';
  }
  if (!voice && end == null) {
    return 'An event somewhere else needs an end time.';
  }
  if (start.isBefore(now.subtract(const Duration(minutes: 5)))) {
    return 'The start time has passed.';
  }
  if (end != null && !end.isAfter(start)) return 'It must end after it starts.';
  return null;
}

String _icsTime(DateTime time) {
  final t = time.toUtc();
  final year = t.year.toString().padLeft(4, '0');
  return '$year${_two(t.month)}${_two(t.day)}T'
      '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}Z';
}

String _icsText(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\r', r'\n')
    .replaceAll('\n', r'\n');

/// Builds an iCalendar (RFC 5545) document for adding [event] to a calendar.
/// Without an explicit end time, defaults to a one-hour duration.
String buildIcs(
  AccordScheduledEvent event, {
  required String where,
  required DateTime now,
}) {
  final start = event.start ?? now;
  final end = event.end ?? start.add(const Duration(hours: 1));
  final safeId = event.id.replaceAll(RegExp(r'[\r\n]'), '');
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//daccord//events//EN',
    'BEGIN:VEVENT',
    'UID:event-$safeId@daccord',
    'DTSTAMP:${_icsTime(now)}',
    'DTSTART:${_icsTime(start)}',
    'DTEND:${_icsTime(end)}',
    'SUMMARY:${_icsText(event.name)}',
    if (event.description != null && event.description!.isNotEmpty)
      'DESCRIPTION:${_icsText(event.description!)}',
    if (where.isNotEmpty) 'LOCATION:${_icsText(where)}',
    'END:VEVENT',
    'END:VCALENDAR',
  ];
  return '${lines.join('\r\n')}\r\n';
}

/// Builds a filesystem-safe `.ics` file name for [event].
String icsFileName(AccordScheduledEvent event) {
  final slug = event.name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return '${slug.isEmpty ? 'event' : slug}.ics';
}
