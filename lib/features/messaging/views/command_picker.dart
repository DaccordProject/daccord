import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/messaging/controllers/app_commands.dart';
import 'package:bonfire/features/messaging/utils/interaction_logic.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_platform/universal_platform.dart';

const double _minTouchTarget = 44;

/// The slash commands matching what's typed after `/`, above the message
/// box. Hidden when nothing matches.
class CommandPopup extends ConsumerWidget {
  const CommandPopup({
    super.key,
    required this.serverKey,
    required this.spaceId,
    required this.query,
    required this.onPick,
    this.highlighted = 0,
  });

  final String serverKey;
  final String spaceId;
  final String query;
  final ValueChanged<AccordCommand> onPick;

  /// Row highlighted by desktop ↑/↓ keyboard navigation.
  final int highlighted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final desktop = shouldUseDesktopLayout(context);
    final touchTarget = !desktop || UniversalPlatform.isMobile;
    final commands = ref.watch(
      spaceCommandsControllerProvider(serverKey, spaceId),
    );
    final matches = matchCommands(commands ?? const [], query);
    if (matches.isEmpty) return const SizedBox.shrink();
    final highlightedIndex = highlighted.clamp(0, matches.length - 1);
    return Container(
      key: const Key('command-popup'),
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      padding: const EdgeInsets.symmetric(vertical: 4),
      constraints: BoxConstraints(maxHeight: desktop ? 280 : 220),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.foreground, width: 1),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, command) in matches.indexed)
              InkWell(
                key: ValueKey('command-${command.name}'),
                onTap: () => onPick(command),
                child: ColoredBox(
                  color: desktop && index == highlightedIndex
                      ? colors.foreground
                      : Colors.transparent,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: touchTarget ? _minTouchTarget : 32,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: touchTarget ? 8 : 6,
                      ),
                      child: desktop
                          ? _buildDesktopRow(command, theme, colors)
                          : _buildMobileRow(command, theme, colors),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopRow(
    AccordCommand command,
    ThemeData theme,
    BonfireThemeExtension colors,
  ) {
    return Row(
      children: [
        Icon(Icons.terminal, size: 14, color: colors.gray),
        const SizedBox(width: 8),
        Text('/${command.name}', style: theme.textTheme.titleSmall),
        for (final option in command.options.where((o) => o.required))
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Text(
              option.name,
              style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
            ),
          ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            command.description,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
          ),
        ),
        if (command.applicationName.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              command.applicationName,
              style: theme.textTheme.labelSmall!.copyWith(color: colors.gray),
            ),
          ),
      ],
    );
  }

  Widget _buildMobileRow(
    AccordCommand command,
    ThemeData theme,
    BonfireThemeExtension colors,
  ) {
    final requiredOptions = command.options.where((o) => o.required);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Icon(Icons.terminal, size: 15, color: colors.gray),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      '/${command.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  for (final option in requiredOptions.take(2))
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(
                        option.name,
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: colors.gray,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (command.applicationName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  command.applicationName,
                  style: theme.textTheme.labelSmall!.copyWith(
                    color: colors.gray,
                  ),
                ),
              ),
          ],
        ),
        if (command.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 23, top: 2),
            child: Text(
              command.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
            ),
          ),
      ],
    );
  }
}

/// The options of a picked slash command, filled in before running it:
/// a text field per text or number option, a list for fixed choices, a
/// switch for yes/no, and member / channel / role pickers.
class CommandForm extends ConsumerStatefulWidget {
  const CommandForm({
    super.key,
    required this.serverKey,
    required this.spaceId,
    required this.command,
    required this.onRun,
    required this.onCancel,
  });

  final String serverKey;
  final String spaceId;
  final AccordCommand command;

  /// Runs the command with `{name, value}` options; resolves to the reason it
  /// failed, or null.
  final Future<String?> Function(List<Map<String, dynamic>> options) onRun;
  final VoidCallback onCancel;

  @override
  ConsumerState<CommandForm> createState() => _CommandFormState();
}

class _CommandFormState extends ConsumerState<CommandForm> {
  final _text = <String, TextEditingController>{};
  final _picks = <String, Object?>{};
  String? _error;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    for (final option in widget.command.options) {
      if (_isTyped(option)) _text[option.name] = TextEditingController();
      if (option.type == 'boolean') _picks[option.name] = false;
    }
  }

  @override
  void dispose() {
    for (final controller in _text.values) {
      controller.dispose();
    }
    super.dispose();
  }

  bool _isTyped(AccordCommandOption option) =>
      option.choices.isEmpty &&
      const {'string', 'integer', 'number'}.contains(option.type);

  Future<void> _run() async {
    if (_running) return;
    final raw = <String, Object?>{
      for (final entry in _text.entries) entry.key: entry.value.text,
      ..._picks,
    };
    final collected = collectOptions(widget.command, raw);
    if (collected.error != null) {
      setState(() => _error = collected.error);
      return;
    }
    setState(() {
      _running = true;
      _error = null;
    });
    final error = await widget.onRun(collected.options);
    if (!mounted) return;
    setState(() {
      _running = false;
      _error = error;
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onCancel();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _field(
    AccordCommandOption option, {
    required bool desktop,
    required bool touchTarget,
    required AccordCommandOption? firstTyped,
  }) {
    final label = option.required ? option.name : '${option.name} (optional)';
    if (_isTyped(option)) {
      final numeric = option.type != 'string';
      final textField = TextField(
        key: ValueKey('command-option-${option.name}'),
        controller: _text[option.name],
        autofocus: option == firstTyped,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(signed: true, decimal: true)
            : TextInputType.text,
        textInputAction: TextInputAction.send,
        onSubmitted: (_) => _run(),
        decoration: InputDecoration(
          isDense: desktop,
          labelText: label,
          helperText: option.description.isEmpty ? null : option.description,
          helperMaxLines: 1,
        ),
      );
      if (!desktop) {
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minTouchTarget),
          child: textField,
        );
      }
      return SizedBox(
        width: option.type == 'string' ? 260 : 120,
        child: textField,
      );
    }
    if (option.type == 'boolean') {
      return FilterChip(
        key: ValueKey('command-option-${option.name}'),
        label: Text(option.name),
        tooltip: option.description,
        materialTapTargetSize: touchTarget
            ? MaterialTapTargetSize.padded
            : MaterialTapTargetSize.shrinkWrap,
        selected: _picks[option.name] == true,
        onSelected: (value) => setState(() => _picks[option.name] = value),
      );
    }
    final items = _choicesFor(option);
    final dropdown = DropdownButton<Object?>(
      key: ValueKey('command-option-${option.name}'),
      isExpanded: !desktop,
      itemHeight: touchTarget ? kMinInteractiveDimension : null,
      hint: Text(label),
      value: items.any((i) => i.value == _picks[option.name])
          ? _picks[option.name]
          : null,
      onChanged: (value) => setState(() => _picks[option.name] = value),
      items: [
        if (!option.required)
          const DropdownMenuItem<Object?>(value: null, child: Text('—')),
        ...items,
      ],
    );
    if (touchTarget) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _minTouchTarget),
        child: dropdown,
      );
    }
    return dropdown;
  }

  List<DropdownMenuItem<Object?>> _choicesFor(AccordCommandOption option) {
    if (option.choices.isNotEmpty) {
      return [
        for (final choice in option.choices)
          DropdownMenuItem<Object?>(
            value: choice.value,
            child: Text(choice.name, overflow: TextOverflow.ellipsis),
          ),
      ];
    }
    switch (option.type) {
      case 'user':
        final members =
            ref.watch(
              accordMembersControllerProvider(widget.serverKey, widget.spaceId),
            ) ??
            const <String, AccordMember>{};
        return [
          for (final member in members.values)
            DropdownMenuItem<Object?>(
              value: member.userId,
              child: Text(
                accordMemberName(member),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ];
      case 'channel':
        final channels =
            ref.watch(
              accordChannelsControllerProvider(
                widget.serverKey,
                widget.spaceId,
              ),
            ) ??
            const <AccordChannel>[];
        return [
          for (final channel in channels.where((c) => c.type != 'category'))
            DropdownMenuItem<Object?>(
              value: channel.id,
              child: Text(
                '#${channel.name ?? channel.id}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ];
      case 'role':
        final roles =
            ref.watch(
              spacesControllerProvider.select(
                (spaces) => spaces
                    ?.firstWhereOrNull((s) => s.id == widget.spaceId)
                    ?.roles,
              ),
            ) ??
            const <AccordRole>[];
        return [
          for (final role in roles)
            DropdownMenuItem<Object?>(
              value: role.id,
              child: Text(role.name, overflow: TextOverflow.ellipsis),
            ),
        ];
      default:
        return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final desktop = shouldUseDesktopLayout(context);
    final touchTarget = !desktop || UniversalPlatform.isMobile;
    final command = widget.command;
    final firstTyped = command.options.firstWhereOrNull(_isTyped);
    final buttonConstraints = BoxConstraints(
      minWidth: touchTarget ? _minTouchTarget : 36,
      minHeight: touchTarget ? _minTouchTarget : 36,
    );
    final cancelButton = IconButton(
      key: const Key('command-cancel'),
      tooltip: 'Cancel (Esc)',
      constraints: buttonConstraints,
      onPressed: widget.onCancel,
      icon: const Icon(Icons.close, size: 18),
    );
    final runButton = IconButton(
      key: const Key('command-run'),
      tooltip: 'Run /${command.name}',
      constraints: buttonConstraints,
      onPressed: _running ? null : _run,
      icon: _running
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.send, size: 20, color: colors.dirtyWhite),
    );
    final commandChip = Chip(
      avatar: const Icon(Icons.terminal, size: 14),
      label: Text('/${command.name}'),
      visualDensity: desktop ? VisualDensity.compact : VisualDensity.standard,
    );

    return Focus(
      onKeyEvent: _onKey,
      child: Padding(
        key: const Key('command-form'),
        padding: const EdgeInsets.fromLTRB(8, 6, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (desktop)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: commandChip,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final option in command.options)
                              _field(
                                option,
                                desktop: true,
                                touchTarget: touchTarget,
                                firstTyped: firstTyped,
                              ),
                            if (command.options.isEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(
                                  command.description,
                                  style: theme.textTheme.bodyMedium!.copyWith(
                                    color: colors.gray,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  cancelButton,
                  runButton,
                ],
              )
            else ...[
              Row(
                children: [
                  Flexible(child: commandChip),
                  const Spacer(),
                  cancelButton,
                  runButton,
                ],
              ),
              if (command.options.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                  child: Text(
                    command.description,
                    style: theme.textTheme.bodyMedium!.copyWith(
                      color: colors.gray,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final option in command.options)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _field(
                              option,
                              desktop: false,
                              touchTarget: touchTarget,
                              firstTyped: firstTyped,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall!.copyWith(color: colors.red),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Under the message box: "Sending /play…" while a command waits for its
/// bot, then "The application did not respond." if it never answers.
class InteractionStatusLine extends ConsumerWidget {
  const InteractionStatusLine({
    super.key,
    required this.channelId,
    this.serverKey = '',
  });

  final String channelId;
  final String serverKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(
      interactionTrackerProvider.select(
        (all) => all.values
            .where(
              (p) =>
                  p.channelId == channelId &&
                  p.commandName != null &&
                  (serverKey.isEmpty || p.serverKey == serverKey),
            )
            .toList(),
      ),
    );
    if (pending.isEmpty) return const SizedBox.shrink();
    final latest = pending.last;
    final colors = BonfireThemeExtension.of(context);
    final style = Theme.of(context).textTheme.bodySmall!;
    final touchTarget =
        !shouldUseDesktopLayout(context) || UniversalPlatform.isMobile;
    return Padding(
      key: const Key('interaction-status'),
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 0),
      child: Row(
        children: [
          if (latest.failed)
            Icon(Icons.error_outline, size: 14, color: colors.red)
          else
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              latest.failed
                  ? 'The application did not respond to /${latest.commandName}.'
                  : 'Sending /${latest.commandName}…',
              style: style.copyWith(
                color: latest.failed ? colors.red : colors.gray,
              ),
            ),
          ),
          if (latest.failed)
            IconButton(
              tooltip: 'Dismiss',
              constraints: BoxConstraints(
                minWidth: touchTarget ? _minTouchTarget : 32,
                minHeight: touchTarget ? _minTouchTarget : 32,
              ),
              visualDensity: touchTarget
                  ? VisualDensity.standard
                  : VisualDensity.compact,
              onPressed: () => ref
                  .read(interactionTrackerProvider.notifier)
                  .dismiss(latest.id, serverKey: latest.serverKey),
              icon: const Icon(Icons.close, size: 14),
            ),
        ],
      ),
    );
  }
}
