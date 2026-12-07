import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/responsive_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

EdgeInsets _responsiveDialogInsetPadding(BuildContext context) {
  return MediaQuery.sizeOf(context).width < 600
      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
      : const EdgeInsets.symmetric(horizontal: 40, vertical: 24);
}

/// Shows [spaceId]'s welcome screen once per `(server, space)` the first time
/// the space is opened with an enabled welcome screen. Renders nothing itself.
class WelcomeScreenGate extends ConsumerStatefulWidget {
  const WelcomeScreenGate({
    super.key,
    required this.spaceId,
    required this.onOpenChannel,
  });

  final String spaceId;
  final ValueChanged<String> onOpenChannel;

  @override
  ConsumerState<WelcomeScreenGate> createState() => _WelcomeScreenGateState();
}

class _WelcomeScreenGateState extends ConsumerState<WelcomeScreenGate> {
  String? _checkedKey;
  String? _scheduledKey;
  bool _dialogOpen = false;

  Future<void> _check({
    required String serverKey,
    required String spaceId,
    required String entityKey,
  }) async {
    if (!mounted || _dialogOpen || _checkedKey == entityKey) return;
    if (widget.spaceId != spaceId) return;
    if ((ref.readActiveServerKey() ?? '') != serverKey) return;

    final settings = ref.read(settingsControllerProvider);
    if (settings.isWelcomeSeen(serverKey, spaceId)) {
      _checkedKey = entityKey;
      return;
    }

    final client = ref.accordClient;
    if (client == null) return;

    _checkedKey = entityKey;
    final result = await client.welcomeScreen.get(spaceId);
    final screen = result.data;
    if (!mounted || widget.spaceId != spaceId) return;
    if ((ref.readActiveServerKey() ?? '') != serverKey) return;
    if (!result.ok || screen is! AccordWelcomeScreen || !screen.enabled) return;
    if (ref
        .read(settingsControllerProvider)
        .isWelcomeSeen(serverKey, spaceId)) {
      return;
    }

    _dialogOpen = true;
    String? picked;
    try {
      picked = await showDialog<String>(
        context: context,
        builder: (_) => WelcomeScreenDialog(spaceId: spaceId, screen: screen),
      );
    } finally {
      _dialogOpen = false;
      if (mounted) {
        ref
            .read(settingsControllerProvider.notifier)
            .markWelcomeSeen(serverKey, spaceId);
      }
    }
    if (picked != null &&
        mounted &&
        (ref.readActiveServerKey() ?? '') == serverKey) {
      widget.onOpenChannel(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverKey = ref.watchActiveServerKey() ?? '';
    final client = ref.watch(
      accordAuthProvider.select(
        (s) => s is AccordAuthLoggedIn ? s.client : null,
      ),
    );
    final spaceId = widget.spaceId;
    final entityKey = ServerEntityKey(serverKey, spaceId).encoded;
    if (client != null &&
        _checkedKey != entityKey &&
        _scheduledKey != entityKey) {
      _scheduledKey = entityKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scheduledKey == entityKey) _scheduledKey = null;
        _check(serverKey: serverKey, spaceId: spaceId, entityKey: entityKey);
      });
    }
    return const SizedBox.shrink();
  }
}

/// Modal showing a space's welcome message and recommended starting channels.
/// Tapping a recommended channel pops the dialog with its channel ID.
class WelcomeScreenDialog extends ConsumerWidget {
  const WelcomeScreenDialog({
    super.key,
    required this.spaceId,
    required this.screen,
  });

  final String spaceId;
  final AccordWelcomeScreen screen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final space = ref.watch(
      spacesControllerProvider.select(
        (spaces) => spaces?.firstWhereOrNull((s) => s.id == spaceId),
      ),
    );
    final channels =
        ref.watch(
          accordChannelsControllerProvider(
            ref.watchActiveServerKey() ?? '',
            spaceId,
          ),
        ) ??
        const <AccordChannel>[];
    final description = screen.description?.trim();
    final hasDescription = description != null && description.isNotEmpty;
    final hasBody = hasDescription || screen.channels.isNotEmpty;

    return Dialog(
      key: const Key('welcome-screen'),
      insetPadding: _responsiveDialogInsetPadding(context),
      child: ConstrainedBox(
        constraints: dialogConstraints(context, maxWidth: 440, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Welcome to ${space?.name ?? 'the space'}!',
                style: theme.textTheme.titleMedium,
              ),
              if (hasBody) ...[
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    key: const Key('welcome-screen-scroll'),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (hasDescription)
                          Text(description, style: theme.textTheme.bodyMedium),
                        if (screen.channels.isNotEmpty) ...[
                          if (hasDescription) const SizedBox(height: 12),
                          Text(
                            'WHERE TO START',
                            style: theme.textTheme.labelSmall!.copyWith(
                              color: colors.gray,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          for (final item in screen.channels)
                            _WelcomeChannelTile(
                              item: item,
                              channelName: channels
                                  .firstWhereOrNull(
                                    (c) => c.id == item.channelId,
                                  )
                                  ?.name,
                              onTap: () =>
                                  Navigator.of(context).pop(item.channelId),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  key: const Key('welcome-dismiss'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Got it'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WelcomeChannelTile extends StatelessWidget {
  const _WelcomeChannelTile({
    required this.item,
    required this.channelName,
    required this.onTap,
  });

  final AccordWelcomeChannel item;
  final String? channelName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final emoji = item.emoji?.trim();
    final leading = (emoji == null || emoji.isEmpty) ? '#' : emoji;
    final desc = item.description.trim();
    final channelLabel = channelName == null ? null : '#$channelName';

    return ListTile(
      key: ValueKey('welcome-channel-${item.channelId}'),
      contentPadding: EdgeInsets.zero,
      leading: SizedBox(
        width: 32,
        child: Center(
          child: Text(leading, style: const TextStyle(fontSize: 20)),
        ),
      ),
      title: Text(
        desc.isNotEmpty ? desc : (channelLabel ?? item.channelId),
        style: theme.textTheme.bodyMedium,
      ),
      subtitle: desc.isNotEmpty && channelLabel != null
          ? Text(
              channelLabel,
              style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
            )
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// Opens the welcome screen editor for [spaceId] (requires `manage_space`).
Future<void> showWelcomeScreenEditor(
  BuildContext context, {
  required String spaceId,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => WelcomeScreenEditor(spaceId: spaceId),
  );
}

class WelcomeScreenEditor extends ConsumerStatefulWidget {
  const WelcomeScreenEditor({super.key, required this.spaceId});

  final String spaceId;

  @override
  ConsumerState<WelcomeScreenEditor> createState() =>
      _WelcomeScreenEditorState();
}

class _WelcomeRowData {
  _WelcomeRowData({this.channelId, String description = '', String emoji = ''})
    : description = TextEditingController(text: description),
      emoji = TextEditingController(text: emoji);

  String? channelId;
  final TextEditingController description;
  final TextEditingController emoji;

  void dispose() {
    description.dispose();
    emoji.dispose();
  }
}

class _WelcomeScreenEditorState extends ConsumerState<WelcomeScreenEditor> {
  final _description = TextEditingController();
  final _rows = <_WelcomeRowData>[];
  bool _enabled = false;
  bool _loaded = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _description.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.accordClient;
    if (client == null) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _error = 'Not connected';
      });
      return;
    }
    final result = await client.welcomeScreen.get(widget.spaceId);
    if (!mounted) return;
    final screen = result.data;
    setState(() {
      _loaded = true;
      if (result.ok && screen is AccordWelcomeScreen) {
        _enabled = screen.enabled;
        _description.text = screen.description ?? '';
        _rows.addAll([
          for (final c in screen.channels)
            _WelcomeRowData(
              channelId: c.channelId,
              description: c.description,
              emoji: c.emoji ?? '',
            ),
        ]);
      } else {
        _error = result.errorMessageOr('Could not load the welcome screen');
      }
    });
  }

  Future<void> _save() async {
    final client = ref.accordClient;
    if (client == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final trimmedDescription = _description.text.trim();
    final screen = AccordWelcomeScreen(
      enabled: _enabled,
      description: trimmedDescription.isEmpty ? null : trimmedDescription,
      channels: [
        for (final row in _rows)
          if (row.channelId != null)
            AccordWelcomeChannel(
              channelId: row.channelId!,
              description: row.description.text.trim(),
              emoji: row.emoji.text.trim().isEmpty
                  ? null
                  : row.emoji.text.trim(),
            ),
      ],
    );
    final result = await client.welcomeScreen.update(widget.spaceId, screen);
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _saving = false;
        _error = result.errorMessageOr('Could not save the welcome screen');
      });
      return;
    }
    Navigator.of(context).pop();
  }

  void _removeRow(_WelcomeRowData row) {
    setState(() => _rows.remove(row));
    row.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final channels =
        (ref.watch(
                  accordChannelsControllerProvider(
                    ref.watchActiveServerKey() ?? '',
                    widget.spaceId,
                  ),
                ) ??
                const <AccordChannel>[])
            .where((c) => c.type != 'category')
            .toList();

    return Dialog(
      insetPadding: _responsiveDialogInsetPadding(context),
      child: ConstrainedBox(
        constraints: dialogConstraints(context, maxWidth: 520, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Welcome screen', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              if (!_loaded)
                const SizedBox(
                  height: 80,
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SwitchListTile(
                          key: const Key('welcome-enabled'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Show to new members'),
                          value: _enabled,
                          onChanged: _saving
                              ? null
                              : (v) => setState(() => _enabled = v),
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          key: const Key('welcome-description'),
                          controller: _description,
                          enabled: !_saving,
                          maxLength: 140,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'What is this space about?',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final row in _rows)
                          _WelcomeChannelRow(
                            key: ObjectKey(row),
                            row: row,
                            channels: channels,
                            enabled: !_saving,
                            onChannelChanged: (v) =>
                                setState(() => row.channelId = v),
                            onRemove: () => _removeRow(row),
                          ),
                        if (_rows.length < 5)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const Key('welcome-add-channel'),
                              onPressed: _saving
                                  ? null
                                  : () => setState(
                                      () => _rows.add(_WelcomeRowData()),
                                    ),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Recommend a channel'),
                            ),
                          ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(_error!, style: TextStyle(color: colors.red)),
                        ],
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('welcome-save'),
                    onPressed: _saving || !_loaded ? null : _save,
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WelcomeChannelRow extends StatelessWidget {
  const _WelcomeChannelRow({
    super.key,
    required this.row,
    required this.channels,
    required this.enabled,
    required this.onChannelChanged,
    required this.onRemove,
  });

  final _WelcomeRowData row;
  final List<AccordChannel> channels;
  final bool enabled;
  final ValueChanged<String?> onChannelChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final selectedChannel = channels.any((c) => c.id == row.channelId)
        ? row.channelId
        : null;

    Widget emojiField() => SizedBox(
      width: 56,
      child: TextField(
        controller: row.emoji,
        enabled: enabled,
        maxLength: 4,
        decoration: const InputDecoration(
          labelText: 'Emoji',
          counterText: '',
          isDense: true,
          border: OutlineInputBorder(),
        ),
      ),
    );

    Widget channelField() => DropdownButtonFormField<String>(
      initialValue: selectedChannel,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Channel',
        isDense: true,
        border: OutlineInputBorder(),
      ),
      items: [
        for (final c in channels)
          DropdownMenuItem(
            value: c.id,
            child: Text('#${c.name ?? c.id}', overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: enabled ? onChannelChanged : null,
    );

    Widget descriptionField() => TextField(
      controller: row.description,
      enabled: enabled,
      maxLength: 50,
      decoration: const InputDecoration(
        labelText: 'Why go there',
        counterText: '',
        isDense: true,
        border: OutlineInputBorder(),
      ),
    );

    Widget removeButton() => IconButton(
      tooltip: 'Remove',
      onPressed: enabled ? onRemove : null,
      icon: const Icon(Icons.close, size: 18),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 400) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    emojiField(),
                    const SizedBox(width: 8),
                    Expanded(child: channelField()),
                    removeButton(),
                  ],
                ),
                const SizedBox(height: 8),
                descriptionField(),
              ],
            );
          }
          return Row(
            children: [
              emojiField(),
              const SizedBox(width: 8),
              SizedBox(width: 150, child: channelField()),
              const SizedBox(width: 8),
              Expanded(child: descriptionField()),
              removeButton(),
            ],
          );
        },
      ),
    );
  }
}
