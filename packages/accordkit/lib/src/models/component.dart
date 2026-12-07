import '../utils/json_utils.dart';

/// Message flag: only the member who triggered the interaction sees the message.
const int accordMessageFlagEphemeral = 1 << 6;

/// Message flag: the application is still preparing its deferred response.
const int accordMessageFlagLoading = 1 << 7;

/// Visual style of a message button component.
enum AccordButtonStyle { primary, secondary, success, danger, link }

/// An interactive component attached to a bot message (inside an action row).
sealed class AccordMessageComponent {
  const AccordMessageComponent();
}

/// A clickable button in a message action row.
class AccordButtonComponent extends AccordMessageComponent {
  const AccordButtonComponent({
    required this.style,
    required this.label,
    this.emoji,
    this.customId,
    this.url,
    this.disabled = false,
  });

  final AccordButtonStyle style;
  final String label;

  /// A unicode emoji (or custom emoji display name).
  final String? emoji;
  final String? customId;
  final String? url;
  final bool disabled;
}

/// One selectable choice inside an [AccordSelectComponent].
class AccordSelectOption {
  const AccordSelectOption({
    required this.label,
    required this.value,
    this.description,
    this.emoji,
    this.isDefault = false,
  });

  final String label;
  final String value;
  final String? description;
  final String? emoji;
  final bool isDefault;
}

/// A dropdown / multi-select menu in a message action row.
class AccordSelectComponent extends AccordMessageComponent {
  const AccordSelectComponent({
    required this.customId,
    required this.options,
    this.placeholder,
    this.minValues = 1,
    this.maxValues = 1,
    this.disabled = false,
  });

  final String customId;
  final List<AccordSelectOption> options;
  final String? placeholder;
  final int minValues;
  final int maxValues;
  final bool disabled;
}

String? _emojiText(Object? raw) {
  if (raw is String && raw.isNotEmpty) return raw;
  final map = asMap(raw);
  if (map != null) {
    final name = map['name'];
    if (name is String && name.isNotEmpty) return name;
  }
  return null;
}

AccordButtonStyle _buttonStyle(Object? raw) => switch (raw) {
      'primary' || 1 => AccordButtonStyle.primary,
      'success' || 3 => AccordButtonStyle.success,
      'danger' || 4 => AccordButtonStyle.danger,
      'link' || 5 => AccordButtonStyle.link,
      _ => AccordButtonStyle.secondary,
    };

/// Parses action rows from a message's raw `components` JSON.
///
/// Malformed rows or components are skipped gracefully so messages remain
/// renderable even if a server or bot sends unknown or partial component types.
List<List<AccordMessageComponent>> parseAccordComponents(Object? raw) {
  final rawRows = asList(raw);
  if (rawRows == null) return const [];
  final rows = <List<AccordMessageComponent>>[];
  for (final rawRow in rawRows) {
    final row = asMap(rawRow);
    final rawItems = asList(row?['components']);
    if (row == null || rawItems == null) continue;
    final items = <AccordMessageComponent>[];
    for (final rawItem in rawItems) {
      final item = asMap(rawItem);
      if (item == null) continue;
      final type = item['type'];
      if (type == 'button' || type == 2) {
        final style = _buttonStyle(item['style']);
        final label = item['label'] is String ? item['label'] as String : '';
        final customId = item['custom_id'] is String &&
                (item['custom_id'] as String).isNotEmpty
            ? item['custom_id'] as String
            : null;
        final url = item['url'] is String && (item['url'] as String).isNotEmpty
            ? item['url'] as String
            : null;
        if (style == AccordButtonStyle.link ? url == null : customId == null) {
          continue;
        }
        items.add(
          AccordButtonComponent(
            style: style,
            label: label,
            emoji: _emojiText(item['emoji']),
            customId: customId,
            url: url,
            disabled: item['disabled'] == true,
          ),
        );
      } else if (type == 'select' || type == 3) {
        final customId = item['custom_id'];
        if (customId is! String || customId.isEmpty) continue;
        final seenValues = <String>{};
        final options = <AccordSelectOption>[];
        for (final rawOption in asList(item['options']) ?? const <dynamic>[]) {
          final option = asMap(rawOption);
          if (option == null) continue;
          final label = option['label'];
          final value = option['value'];
          if (label is! String || value is! String) continue;
          if (!seenValues.add(value)) continue;
          options.add(
            AccordSelectOption(
              label: label,
              value: value,
              description: option['description'] is String
                  ? option['description'] as String
                  : null,
              emoji: _emojiText(option['emoji']),
              isDefault: option['default'] == true,
            ),
          );
        }
        if (options.isEmpty) continue;
        final rawMin = item['min_values'];
        final rawMax = item['max_values'];
        final maxValues = (rawMax is num && rawMax.toInt() >= 1)
            ? rawMax.toInt().clamp(1, options.length).toInt()
            : 1;
        final minValues = (rawMin is num && rawMin.toInt() >= 0)
            ? rawMin.toInt().clamp(0, maxValues).toInt()
            : 1.clamp(0, maxValues).toInt();
        items.add(
          AccordSelectComponent(
            customId: customId,
            options: options,
            placeholder: item['placeholder'] is String
                ? item['placeholder'] as String
                : null,
            minValues: minValues,
            maxValues: maxValues,
            disabled: item['disabled'] == true,
          ),
        );
      }
    }
    if (items.isNotEmpty) rows.add(items);
  }
  return rows;
}
