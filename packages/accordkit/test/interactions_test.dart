import 'package:accordkit/accordkit.dart';
import 'package:test/test.dart';

import 'support/test_helpers.dart';

void main() {
  group('AccordCommand models', () {
    test('round-trips command, options, and choices from JSON', () {
      final cmd = AccordCommand.fromJson({
        'id': 101,
        'application_id': 202,
        'name': 'play',
        'description': 'Play a track',
        'options': [
          {
            'name': 'query',
            'description': 'Song title or URL',
            'type': 'string',
            'required': true,
            'min_length': 1,
            'max_length': 200,
          },
          {
            'name': 'mode',
            'description': 'Loop mode',
            'type': 'string',
            'choices': [
              {'name': 'Off', 'value': 'off'},
              {'name': 'Track', 'value': 'track'},
            ],
          },
          {
            'name': 'volume',
            'description': 'Volume level',
            'type': 'integer',
            'min_value': 0,
            'max_value': 150,
          },
        ],
        'application': {
          'id': '202',
          'name': 'MusicBot',
          'bot_user_id': 303,
        },
      });

      expect(cmd.id, '101');
      expect(cmd.applicationId, '202');
      expect(cmd.name, 'play');
      expect(cmd.description, 'Play a track');
      expect(cmd.applicationName, 'MusicBot');
      expect(cmd.botUserId, '303');
      expect(cmd.options, hasLength(3));
      expect(cmd.options[0].required, isTrue);
      expect(cmd.options[0].minLength, 1);
      expect(cmd.options[0].maxLength, 200);
      expect(cmd.options[1].choices.map((c) => c.value), ['off', 'track']);
      expect(cmd.options[2].minValue, 0);
      expect(cmd.options[2].maxValue, 150);

      final roundTripped = AccordCommand.fromJson(cmd.toJson());
      expect(roundTripped.id, cmd.id);
      expect(roundTripped.applicationName, 'MusicBot');
      expect(roundTripped.botUserId, '303');
      expect(roundTripped.options, hasLength(3));
      expect(roundTripped.options[1].choices.first.name, 'Off');
    });

    test('parses message interaction and preserves backward compatibility', () {
      final plain = AccordMessage.fromJson({
        'id': '1',
        'channel_id': '2',
        'author_id': '3',
        'content': 'hello',
      });
      expect(plain.interaction, isNull);
      expect(plain.components, isNull);
      expect(plain.parsedComponents, isEmpty);
      expect(plain.isEphemeral, isFalse);
      expect(plain.isLoading, isFalse);
      expect(plain.toJson().containsKey('interaction'), isFalse);
      expect(plain.toJson().containsKey('components'), isFalse);

      final botReply = AccordMessage.fromJson({
        'id': '10',
        'channel_id': '2',
        'author_id': 'bot',
        'content': '',
        'flags': accordMessageFlagEphemeral | accordMessageFlagLoading,
        'interaction': {
          'id': 77,
          'type': 'application_command',
          'name': 'play',
          'user_id': 88,
        },
      });
      expect(botReply.isEphemeral, isTrue);
      expect(botReply.isLoading, isTrue);
      expect(botReply.interaction?.id, '77');
      expect(botReply.interaction?.type, 'application_command');
      expect(botReply.interaction?.name, 'play');
      expect(botReply.interaction?.userId, '88');
      final json = botReply.toJson();
      final interactionJson = json['interaction'] as Map<String, dynamic>;
      expect(interactionJson['user_id'], '88');
      expect(interactionJson['name'], 'play');
    });
  });

  group('parseAccordComponents', () {
    test('parses buttons and selects in string and numeric wire formats', () {
      final rows = parseAccordComponents([
        {
          'type': 'action_row',
          'components': [
            {
              'type': 'button',
              'style': 'primary',
              'label': 'Pause',
              'custom_id': 'pause',
            },
            {
              'type': 2,
              'style': 5,
              'label': 'Docs',
              'url': 'https://daccord.gg',
            },
            {
              'type': 2,
              'style': 5,
              'label': 'Missing URL',
            },
            {
              'type': 'button',
              'style': 'danger',
              'label': 'Stop',
              'custom_id': 'stop',
              'disabled': true,
              'emoji': {'name': '⏹'},
            },
            {
              'type': 'button',
              'style': 'success',
              'label': 'Empty custom_id',
              'custom_id': '',
            },
          ],
        },
        {
          'type': 1,
          'components': [
            {
              'type': 'select',
              'custom_id': 'quality',
              'placeholder': 'Pick quality',
              'min_values': 1,
              'max_values': 2,
              'options': [
                {
                  'label': 'High',
                  'value': 'high',
                  'description': '320kbps',
                  'emoji': '🔊',
                  'default': true,
                },
                {
                  'label': 'Duplicate High',
                  'value': 'high',
                },
                {
                  'label': 'Low',
                  'value': 'low',
                },
              ],
            },
          ],
        },
        'ignored-junk',
      ]);

      expect(rows, hasLength(2));
      final buttons = rows[0].cast<AccordButtonComponent>();
      expect(buttons.map((b) => b.label), ['Pause', 'Docs', 'Stop']);
      expect(buttons[0].style, AccordButtonStyle.primary);
      expect(buttons[1].style, AccordButtonStyle.link);
      expect(buttons[1].url, 'https://daccord.gg');
      expect(buttons[2].style, AccordButtonStyle.danger);
      expect(buttons[2].disabled, isTrue);
      expect(buttons[2].emoji, '⏹');

      final select = rows[1].single as AccordSelectComponent;
      expect(select.customId, 'quality');
      expect(select.placeholder, 'Pick quality');
      expect(select.minValues, 1);
      expect(select.maxValues, 2);
      // Duplicate option value is deduplicated.
      expect(select.options, hasLength(2));
      expect(select.options.first.emoji, '🔊');
      expect(select.options.first.isDefault, isTrue);
    });

    test('returns empty for null or non-list components', () {
      expect(parseAccordComponents(null), isEmpty);
      expect(parseAccordComponents(<String, dynamic>{}), isEmpty);
      expect(parseAccordComponents('invalid'), isEmpty);
    });

    test('clamps out-of-range select min/max values safely', () {
      final rows = parseAccordComponents([
        {
          'type': 'action_row',
          'components': [
            {
              'type': 3,
              'custom_id': 'pick',
              'min_values': 5,
              'max_values': 10,
              'options': [
                {'label': 'A', 'value': 'a'},
                {'label': 'B', 'value': 'b'},
              ],
            },
          ],
        },
      ]);
      final select = rows.single.single as AccordSelectComponent;
      expect(select.maxValues, 2);
      expect(select.minValues, 2);
    });
  });

  group('InteractionsApi', () {
    late List<CapturedRequest> log;

    setUp(() {
      log = <CapturedRequest>[];
    });

    test('commandsForSpace fetches and deserializes commands', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData([
          {
            'id': 'cmd-1',
            'application_id': 'app-1',
            'name': 'ping',
            'description': 'Check latency',
            'application': {'name': 'Helper', 'bot_user_id': 'bot-1'},
          },
        ]),
      );

      final result = await InteractionsApi(rest).commandsForSpace('space-42');
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/spaces/space-42/commands');
      final commands = (result.data as List<dynamic>).cast<AccordCommand>();
      expect(commands.single.name, 'ping');
      expect(commands.single.applicationName, 'Helper');
    });

    test('runCommand posts application_command interaction payload', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData({'id': 'int-1'}),
      );

      final result = await InteractionsApi(rest).runCommand(
        channelId: 'ch-1',
        commandId: 'cmd-1',
        options: [
          {'name': 'query', 'value': 'daft punk'},
        ],
      );
      expect(result.ok, isTrue);
      expect(log.single.method, 'POST');
      expect(log.single.url.path, '/api/v1/interactions');
      expect(log.single.jsonBody, {
        'type': 'application_command',
        'channel_id': 'ch-1',
        'command_id': 'cmd-1',
        'data': {
          'options': [
            {'name': 'query', 'value': 'daft punk'},
          ],
        },
      });
    });

    test('useComponent posts button and select payloads', () async {
      final rest = mockRest(
        log: log,
        responder: (_) => jsonData({'id': 'int-2'}),
      );

      final api = InteractionsApi(rest);
      await api.useComponent(
        channelId: 'ch-1',
        messageId: 'msg-1',
        customId: 'pause',
      );
      expect(log[0].jsonBody, {
        'type': 'message_component',
        'channel_id': 'ch-1',
        'message_id': 'msg-1',
        'data': {'custom_id': 'pause'},
      });

      await api.useComponent(
        channelId: 'ch-1',
        messageId: 'msg-1',
        customId: 'quality',
        values: ['high', 'low'],
      );
      expect(log[1].jsonBody, {
        'type': 'message_component',
        'channel_id': 'ch-1',
        'message_id': 'msg-1',
        'data': {
          'custom_id': 'quality',
          'values': ['high', 'low'],
        },
      });
    });

    test('AccordClient wires client.interactions', () {
      final client = AccordClient(baseUrl: 'https://accord.example.test');
      addTearDown(client.dispose);
      expect(client.interactions, isA<InteractionsApi>());
    });
  });
}
