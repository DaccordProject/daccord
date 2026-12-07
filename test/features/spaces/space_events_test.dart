import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/spaces/controllers/space_events.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/calendar_export.dart';
import 'package:bonfire/features/spaces/utils/calendar_export_io.dart';
import 'package:bonfire/features/spaces/utils/event_logic.dart';
import 'package:bonfire/features/spaces/views/space_events.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AccordScheduledEvent _event({
  String id = 'e1',
  String name = 'Movie night',
  String status = 'scheduled',
  String start = '2026-11-01T19:00:00+00:00',
  String? end,
  bool? interested,
  int users = 1,
  String type = 'voice',
  String? channelId,
  String? description = 'Popcorn, drinks; bring a blanket',
}) => AccordScheduledEvent.fromJson({
  'id': id,
  'space_id': 's1',
  'name': name,
  'entity_type': type,
  'status': status,
  'start_time': start,
  'end_time': end,
  'channel_id': type == 'voice' ? (channelId ?? 'v1') : null,
  'location': type == 'voice' ? null : 'Park',
  'description': description,
  'user_count': users,
  'interested': interested,
});

class _Events extends SpaceEventsController {
  _Events(this.events);
  final List<AccordScheduledEvent> events;

  @override
  List<AccordScheduledEvent>? build(String serverKey, String spaceId) =>
      sortEvents(events);
}

class _Channels extends AccordChannelsController {
  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => [
    AccordChannel(id: 't1', type: 'text', name: 'general'),
    AccordChannel(id: 'v1', type: 'voice', name: 'Lounge'),
    AccordChannel(id: 'st1', type: 'stage', name: 'Talks'),
  ];
}

void main() {
  group('event logic', () {
    test('live events first, then soonest first; finished ones dropped', () {
      final sorted = sortEvents([
        _event(id: 'later', start: '2026-11-03T10:00:00+00:00'),
        _event(id: 'done', status: 'completed'),
        _event(id: 'canceled', status: 'canceled'),
        _event(id: 'soon', start: '2026-11-02T10:00:00+00:00'),
        _event(
          id: 'live',
          status: 'active',
          start: '2026-11-05T10:00:00+00:00',
        ),
      ]);
      expect(sorted.map((e) => e.id), ['live', 'soon', 'later']);
    });

    test('when labels read relative to today', () {
      final start = DateTime(2026, 11, 1, 20, 30);
      final event = _event(start: start.toUtc().toIso8601String());
      expect(eventWhenLabel(event, DateTime(2026, 11, 1, 9)), 'Today at 20:30');
      expect(
        eventWhenLabel(event, DateTime(2026, 10, 31, 9)),
        'Tomorrow at 20:30',
      );
      expect(
        eventWhenLabel(event, DateTime(2026, 10, 20)),
        'Sun 1 Nov at 20:30',
      );
      expect(
        eventWhenLabel(_event(status: 'active'), DateTime(2026)),
        'Live now',
      );
    });

    test('voice and stage channels can host events; other types cannot', () {
      expect(isEventHostChannelType('voice'), isTrue);
      expect(isEventHostChannelType('stage'), isTrue);
      expect(isEventHostChannelType('text'), isFalse);
      expect(isEventHostChannelType('forum'), isFalse);
      expect(isEventHostChannelType('category'), isFalse);
    });

    test(
      'event management requires manage_events, manage_space, or admin',
      () {
        expect(canManageSpaceEvents({AccordPermission.manageEvents}), isTrue);
        expect(canManageSpaceEvents({AccordPermission.manageSpace}), isTrue);
        expect(canManageSpaceEvents({AccordPermission.administrator}), isTrue);
        expect(
          canManageSpaceEvents({
            AccordPermission.sendMessages,
            AccordPermission.connect,
          }),
          isFalse,
        );
      },
    );

    test('the form mirrors the server rules', () {
      final now = DateTime(2026, 11, 1, 12);
      final start = DateTime(2026, 11, 1, 20);
      String? error({
        String name = 'Party',
        bool voice = true,
        String? channel = 'v1',
        String? location,
        DateTime? begin,
        DateTime? end,
      }) => eventFormError(
        name: name,
        voice: voice,
        channelId: channel,
        location: location,
        start: begin ?? start,
        end: end,
        now: now,
      );
      expect(error(), isNull);
      expect(error(name: ' '), contains('name'));
      expect(error(name: 'a' * 101), contains('name'));
      expect(error(channel: null), contains('channel'));
      expect(error(voice: false, channel: null), contains('where'));
      expect(error(voice: false, location: 'Park'), contains('end time'));
      expect(error(begin: DateTime(2026, 11, 1, 8)), contains('passed'));
      expect(error(end: DateTime(2026, 11, 1, 19)), contains('after'));
    });

    test('the payload is in UTC with the right fields', () {
      final payload = eventPayload(
        name: ' Picnic ',
        description: ' ',
        voice: false,
        location: ' Park ',
        start: DateTime.utc(2026, 11, 1, 10),
        end: DateTime.utc(2026, 11, 1, 12),
      );
      expect(payload['name'], 'Picnic');
      expect(payload['entity_type'], 'external');
      expect(payload['location'], 'Park');
      expect(payload.containsKey('channel_id'), isFalse);
      expect(payload['start_time'], '2026-11-01T10:00:00.000Z');
      expect(payload['end_time'], '2026-11-01T12:00:00.000Z');
    });

    test('the calendar file is valid RFC 5545 iCalendar with escaping', () {
      final ics = buildIcs(
        _event(
          id: 'e1\r\ninjected',
          name: r'A\B; C, D',
          end: '2026-11-01T22:00:00+00:00',
          description: 'Line 1\r\nLine 2\rLine 3\nPopcorn, drinks; \\hi',
        ),
        where: 'Lounge, voice; room\\2',
        now: DateTime.utc(2026, 10, 23, 8),
      );
      expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
      expect(ics, contains('UID:event-e1injected@daccord\r\n'));
      expect(ics, contains('DTSTART:20261101T190000Z\r\n'));
      expect(ics, contains('DTEND:20261101T220000Z\r\n'));
      expect(ics, contains(r'SUMMARY:A\\B\; C\, D' '\r\n'));
      expect(
        ics,
        contains(
          r'DESCRIPTION:Line 1\nLine 2\nLine 3\nPopcorn\, drinks\; \\hi'
          '\r\n',
        ),
      );
      expect(ics, contains(r'LOCATION:Lounge\, voice\; room\\2' '\r\n'));
      expect(ics, endsWith('END:VCALENDAR\r\n'));

      // Without an explicit end time, it defaults to one hour.
      expect(
        buildIcs(_event(), where: '', now: DateTime.utc(2026)),
        contains('DTEND:20261101T200000Z\r\n'),
      );
      expect(icsFileName(_event()), 'movie-night.ics');
      expect(icsFileName(_event(name: '!!!')), 'event.ics');
    });
  });

  group('calendar export (native)', () {
    test('desktop writes .ics bytes to the chosen file path', () async {
      final dir = await Directory.systemTemp.createTemp('daccord_ics_test_');
      addTearDown(() => dir.delete(recursive: true));
      final dest = '${dir.path}/movie-night.ics';
      final content = buildIcs(
        _event(),
        where: 'Lounge',
        now: DateTime.utc(2026, 10, 23),
      );
      final bytes = Uint8List.fromList(utf8.encode(content));
      final result = await exportCalendarBytesForTesting(
        bytes,
        fileName: 'movie-night.ics',
        isDesktop: true,
        savePicker:
            ({
              required dialogTitle,
              required fileName,
              required bytes,
              required isDesktop,
            }) async => dest,
      );
      expect(result.outcome, CalendarExportOutcome.saved);
      expect(result.ok, isTrue);
      expect(result.path, dest);
      expect(await File(dest).readAsString(), content);
    });

    test('mobile delegates to save sheet without touching dart:io File', () async {
      Uint8List? receivedBytes;
      final bytes = Uint8List.fromList(utf8.encode('BEGIN:VCALENDAR\r\n'));
      final result = await exportCalendarBytesForTesting(
        bytes,
        fileName: 'event.ics',
        isDesktop: false,
        savePicker:
            ({
              required dialogTitle,
              required fileName,
              required bytes,
              required isDesktop,
            }) async {
              receivedBytes = bytes;
              return 'content://com.android.providers.downloads/event.ics';
            },
      );
      expect(result.outcome, CalendarExportOutcome.saved);
      expect(receivedBytes, bytes);
    });

    test('cancellation and errors return structured results', () async {
      final bytes = Uint8List(0);
      final cancelled = await exportCalendarBytesForTesting(
        bytes,
        fileName: 'event.ics',
        isDesktop: true,
        savePicker:
            ({
              required dialogTitle,
              required fileName,
              required bytes,
              required isDesktop,
            }) async => null,
      );
      expect(cancelled.outcome, CalendarExportOutcome.cancelled);
      expect(cancelled.ok, isFalse);

      final failed = await exportCalendarBytesForTesting(
        bytes,
        fileName: 'event.ics',
        isDesktop: false,
        savePicker:
            ({
              required dialogTitle,
              required fileName,
              required bytes,
              required isDesktop,
            }) async => throw StateError('picker unavailable'),
      );
      expect(failed.outcome, CalendarExportOutcome.failed);
      expect(failed.error, isNotNull);
    });
  });

  group('events controller', () {
    test('broadcasts keep our interest; our own echo is not counted twice', () {
      final container = ProviderContainer(
        overrides: [
          spaceEventsControllerProvider(
            'k',
            's1',
          ).overrideWith(() => _Events([_event(interested: true, users: 2)])),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(
        spaceEventsControllerProvider('k', 's1').notifier,
      );
      controller.upsert(_event(users: 3));
      var event = container
          .read(spaceEventsControllerProvider('k', 's1'))!
          .single;
      expect(event.interested, isTrue);
      expect(event.userCount, 3);

      controller.applyInterest('e1', added: true, mine: true);
      event = container.read(spaceEventsControllerProvider('k', 's1'))!.single;
      expect(event.userCount, 3, reason: 'already applied from our request');
      controller.applyInterest('e1', added: true, mine: false);
      event = container.read(spaceEventsControllerProvider('k', 's1'))!.single;
      expect(event.userCount, 4);
      controller.applyInterest('e1', added: false, mine: true);
      event = container.read(spaceEventsControllerProvider('k', 's1'))!.single;
      expect(event.interested, isFalse);
      expect(event.userCount, 3);
      controller.remove('e1');
      expect(container.read(spaceEventsControllerProvider('k', 's1')), isEmpty);
    });
  });

  group('events UI', () {
    testWidgets('SpaceEventsEntry renders upcoming count and live banner', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            spaceEventsControllerProvider('', 's1').overrideWith(
              () => _Events([_event(status: 'active', name: 'Town Hall')]),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const Scaffold(body: SpaceEventsEntry(spaceId: 's1')),
          ),
        ),
      );
      expect(find.text('LIVE · Town Hall'), findsOneWidget);
      expect(find.byIcon(Icons.podcasts), findsOneWidget);
    });

    testWidgets(
      'dialog lists events, toggles interest, and lists stage channels in editor',
      (tester) async {
        final requests = <http.Request>[];
        final server = AccordServer.fromBaseUrl('https://accord.example.test');
        final client = AccordClient(
          token: 't',
          baseUrl: server.baseUrl,
          httpClient: MockClient((request) async {
            requests.add(request);
            return http.Response(
              jsonEncode({
                'data': _event(
                  interested: request.method == 'PUT',
                  users: request.method == 'PUT' ? 2 : 1,
                ).toJson(),
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        addTearDown(client.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(
                AccordAuthLoggedIn(
                  client: client,
                  session: AccordSession(
                    server: server,
                    token: 't',
                    userId: 'u-self',
                    username: 'self',
                  ),
                ),
              ),
              spacesControllerProvider.overrideWithValue([
                AccordSpace(
                  id: 's1',
                  ownerId: 'u-owner',
                  roles: [
                    AccordRole(
                      id: 'r-space',
                      position: 1,
                      permissions: [AccordPermission.manageSpace],
                    ),
                  ],
                ),
              ]),
              accordMembersControllerProvider('', 's1').overrideWithValue({
                'u-self': AccordMember(
                  userId: 'u-self',
                  spaceId: 's1',
                  roles: ['r-space'],
                ),
              }),
              accordChannelsControllerProvider(
                '',
                's1',
              ).overrideWith(_Channels.new),
              spaceEventsControllerProvider(
                '',
                's1',
              ).overrideWith(() => _Events([_event(interested: false)])),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(body: SpaceEventsDialog(spaceId: 's1')),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Movie night'), findsOneWidget);
        expect(find.text('Lounge'), findsOneWidget);
        // Allowed via manage_space permission.
        expect(find.byKey(const Key('event-create')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('event-interested-e1')));
        await tester.pumpAndSettle();
        expect(requests.single.method, 'PUT');
        expect(
          requests.single.url.path,
          endsWith('/spaces/s1/events/e1/users/@me'),
        );
        expect(find.text('Interested'), findsOneWidget);
        expect(find.text('2 interested'), findsOneWidget);

        // Stages and voice channels can host events; text channels are excluded.
        await tester.tap(find.byKey(const Key('event-create')));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        expect(find.text('Lounge'), findsWidgets);
        expect(find.text('Talks'), findsWidgets);
        expect(find.text('general'), findsNothing);
      },
    );

    testWidgets(
      'plain members do not see create/manage controls and mobile layout fits',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final server = AccordServer.fromBaseUrl('https://accord.example.test');
        final client = AccordClient(token: 't', baseUrl: server.baseUrl);
        addTearDown(client.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(
                AccordAuthLoggedIn(
                  client: client,
                  session: AccordSession(
                    server: server,
                    token: 't',
                    userId: 'u-member',
                    username: 'member',
                  ),
                ),
              ),
              spacesControllerProvider.overrideWithValue([
                AccordSpace(
                  id: 's1',
                  ownerId: 'u-owner',
                  roles: [
                    AccordRole(
                      id: 'everyone',
                      position: 0,
                      permissions: [AccordPermission.sendMessages],
                    ),
                  ],
                ),
              ]),
              accordMembersControllerProvider('', 's1').overrideWithValue({
                'u-member': AccordMember(userId: 'u-member', spaceId: 's1'),
              }),
              accordChannelsControllerProvider(
                '',
                's1',
              ).overrideWith(_Channels.new),
              spaceEventsControllerProvider('', 's1').overrideWith(
                () => _Events([
                  _event(
                    id: 'e-stage',
                    name: 'AMA on Stage',
                    channelId: 'st1',
                    interested: false,
                  ),
                ]),
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(body: SpaceEventsDialog(spaceId: 's1')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('AMA on Stage'), findsOneWidget);
        expect(find.text('Talks'), findsOneWidget);
        expect(find.byIcon(Icons.podcasts), findsOneWidget);
        expect(find.byKey(const Key('event-create')), findsNothing);
        expect(find.byKey(const ValueKey('event-menu-e-stage')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
