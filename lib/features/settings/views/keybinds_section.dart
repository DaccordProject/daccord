import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/spaces/utils/home_shortcuts.dart';
import 'package:bonfire/features/spaces/views/keyboard_shortcuts_dialog.dart';
import 'package:bonfire/shared/components/section_header.dart';
import 'package:bonfire/shared/components/settings_scaffold.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Opens the dedicated Keybinds settings screen (pushed on narrow/mobile
/// layouts where the full editor stays tucked out of the main scroll).
Future<void> showKeybindsSettings(BuildContext context) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const KeybindsSettingsScreen()));
}

/// Standalone route hosting [KeybindsSection] inside a [SettingsScaffold].
class KeybindsSettingsScreen extends StatelessWidget {
  const KeybindsSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const SettingsScaffold(
      title: 'Keybinds',
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: KeybindsSection(),
      ),
    );
  }
}

/// Settings › Keybinds: the user's own keybinds (pick an action, record a
/// chord, remove), and the built-in chords, each of which can be re-recorded,
/// removed or restored.
class KeybindsSection extends ConsumerStatefulWidget {
  const KeybindsSection({super.key});

  @override
  ConsumerState<KeybindsSection> createState() => _KeybindsSectionState();
}

class _KeybindsSectionState extends ConsumerState<KeybindsSection> {
  /// Identifier of whichever [_RecordButton] is actively listening, so only
  /// one row records at a time.
  String? _recordingToken;

  void _toggleRecording(String token) {
    setState(() {
      _recordingToken = _recordingToken == token ? null : token;
    });
  }

  void _stopRecording(String token) {
    if (_recordingToken != token || !mounted) return;
    setState(() => _recordingToken = null);
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(settingsControllerProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final keybinds = settings.keybinds;
    final disabled = settings.disabledDefaultKeybinds.toSet();
    final platform = theme.platform;
    final mac = platform == TargetPlatform.macOS;
    final isTouchPlatform =
        platform == TargetPlatform.iOS || platform == TargetPlatform.android;

    final effective = effectiveBindings(
      keybinds,
      disabledDefaults: disabled,
    );
    final shortcutsChord = effective
        .firstWhereOrNull((b) => b.shortcut == HomeShortcut.showShortcuts)
        ?.describe(mac: mac);

    void replace(int index, CustomKeybind keybind) {
      final next = [...keybinds];
      next[index] = keybind;
      controller.setKeybinds(next);
    }

    /// Re-records a built-in: its chord is replaced by the recorded one (kept
    /// with the user's keybinds) and the built-in chord stops working.
    void overrideBuiltIn(HomeShortcut shortcut, CustomKeybind recorded) {
      controller.setKeybinds([
        for (final k in keybinds)
          if (k.action != shortcut.name) k,
        recorded,
      ]);
      controller.setDisabledDefaultKeybinds({...disabled, shortcut.name});
    }

    void removeBuiltIn(HomeShortcut shortcut) =>
        controller.setDisabledDefaultKeybinds({...disabled, shortcut.name});

    void restoreBuiltIn(HomeShortcut shortcut) {
      controller.setKeybinds([
        for (final k in keybinds)
          if (k.action != shortcut.name) k,
      ]);
      controller.setDisabledDefaultKeybinds(
        disabled.where((name) => name != shortcut.name),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Keybinds'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            isTouchPlatform
                ? 'These shortcuts apply when an external hardware keyboard '
                    'is connected. Pick an action, then record the keys you '
                    'want for it.'
                : 'Pick an action, then record the keys you want for it. Your '
                    'keybinds win over the built-in ones when they clash.',
            style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
          ),
        ),
        for (final (index, keybind) in keybinds.indexed)
          _KeybindRow(
            key: ValueKey('keybind-$index'),
            index: index,
            keybind: keybind,
            mac: mac,
            recording: _recordingToken == 'custom-$index',
            onToggleRecording: () => _toggleRecording('custom-$index'),
            onStopRecording: () => _stopRecording('custom-$index'),
            onAction: (action) =>
                replace(index, keybind.copyWith(action: action)),
            onRecorded: (recorded) => replace(index, recorded),
            onRemove: () {
              if (_recordingToken == 'custom-$index') {
                setState(() => _recordingToken = null);
              }
              controller.setKeybinds([
                for (final (i, k) in keybinds.indexed)
                  if (i != index) k,
              ]);
            },
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const Key('keybinds-add'),
              onPressed: () => controller.setKeybinds([
                ...keybinds,
                CustomKeybind(action: HomeShortcut.quickSwitcher.name),
              ]),
              icon: const Icon(Icons.add),
              label: const Text('Add a keybind'),
            ),
          ),
        ),
        const Divider(height: 24),
        const SectionHeader('Built-in keybinds'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            "Record a different chord for any of them, remove one you don't "
            'want, or restore the original.',
            style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
          ),
        ),
        for (final binding in homeShortcutBindings)
          _BuiltInRow(
            key: ValueKey('builtin-${binding.shortcut.name}'),
            binding: binding,
            mac: mac,
            disabled: disabled.contains(binding.shortcut.name),
            replacement: keybinds.lastWhere(
              (k) => k.action == binding.shortcut.name && k.isRecorded,
              orElse: () => const CustomKeybind(action: ''),
            ),
            recording: _recordingToken == 'builtin-${binding.shortcut.name}',
            onToggleRecording: () =>
                _toggleRecording('builtin-${binding.shortcut.name}'),
            onStopRecording: () =>
                _stopRecording('builtin-${binding.shortcut.name}'),
            onRecorded: (recorded) =>
                overrideBuiltIn(binding.shortcut, recorded),
            onRemove: () => removeBuiltIn(binding.shortcut),
            onRestore: () => restoreBuiltIn(binding.shortcut),
          ),
        for (final (chord, label) in composerShortcutRowsFor(mac: mac))
          _ComposerShortcutRow(chord: chord, label: label),
        ListTile(
          key: const Key('keybinds-show-shortcuts'),
          leading: Icon(Icons.list_alt_outlined, color: colors.dirtyWhite),
          title: const Text('Show the shortcuts in force'),
          subtitle: Text(
            shortcutsChord != null
                ? 'Also on $shortcutsChord anywhere in the app'
                : 'Open the shortcut reference',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showKeyboardShortcutsDialog(context),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {this.muted = false});
  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium!.copyWith(
          fontFamily: 'monospace',
          color: muted ? colors.gray : null,
          decoration: muted ? TextDecoration.lineThrough : null,
        ),
      ),
    );
  }
}

/// A built-in chord with Record / Remove / Restore.
class _BuiltInRow extends StatelessWidget {
  const _BuiltInRow({
    super.key,
    required this.binding,
    required this.mac,
    required this.disabled,
    required this.replacement,
    required this.recording,
    required this.onToggleRecording,
    required this.onStopRecording,
    required this.onRecorded,
    required this.onRemove,
    required this.onRestore,
  });

  final HomeShortcutBinding binding;
  final bool mac;
  final bool disabled;

  /// The user's recorded replacement for this action (empty action when
  /// there is none).
  final CustomKeybind replacement;
  final bool recording;
  final VoidCallback onToggleRecording;
  final VoidCallback onStopRecording;
  final ValueChanged<CustomKeybind> onRecorded;
  final VoidCallback onRemove;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final replaced = replacement.isRecorded && disabled;
    final chord = replaced
        ? HomeShortcutBinding.describeChord(
            keyLabel: replacement.keyLabel,
            control: replacement.control,
            shift: replacement.shift,
            alt: replacement.alt,
            mac: mac,
          )
        : binding.describe(mac: mac);
    final subtitleText = replaced
        ? 'Built-in ${binding.describe(mac: mac)} replaced'
        : disabled
        ? 'Removed'
        : null;
    final chip = _Chip(chord, muted: disabled && !replaced);
    final recordButton = _RecordButton(
      key: ValueKey('builtin-record-${binding.shortcut.name}'),
      tooltip: 'Record a different chord',
      compact: true,
      recording: recording,
      onToggleRecording: onToggleRecording,
      onStopRecording: onStopRecording,
      onRecorded: (recorded) => onRecorded(
        CustomKeybind(
          action: binding.shortcut.name,
          keyId: recorded.keyId,
          physicalKey: recorded.physicalKey,
          keyLabel: recorded.keyLabel,
          control: recorded.control,
          shift: recorded.shift,
          alt: recorded.alt,
        ),
      ),
    );
    final actionButton = disabled
        ? IconButton(
            key: ValueKey('builtin-restore-${binding.shortcut.name}'),
            tooltip: 'Restore the built-in chord',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            onPressed: onRestore,
            icon: Icon(Icons.restart_alt, size: 18, color: colors.gray),
          )
        : IconButton(
            key: ValueKey('builtin-remove-${binding.shortcut.name}'),
            tooltip: 'Remove this keybind',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            onPressed: onRemove,
            icon: Icon(Icons.close, size: 18, color: colors.gray),
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(binding.label, style: theme.textTheme.bodyMedium),
                if (subtitleText != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitleText,
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: colors.gray,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [chip, recordButton, actionButton],
                ),
              ],
            ),
          );
        }
        return ListTile(
          dense: true,
          title: Text(binding.label),
          subtitle: subtitleText != null ? Text(subtitleText) : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              chip,
              const SizedBox(width: 4),
              recordButton,
              actionButton,
            ],
          ),
        );
      },
    );
  }
}

/// Read-only composer shortcut row that stacks cleanly on narrow viewports.
class _ComposerShortcutRow extends StatelessWidget {
  const _ComposerShortcutRow({required this.chord, required this.label});

  final String chord;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 400) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 4),
                _Chip(chord),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Row(
            children: [
              Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
              const SizedBox(width: 12),
              _Chip(chord),
            ],
          ),
        );
      },
    );
  }
}

/// One of the user's keybinds: action picker, record button, remove.
class _KeybindRow extends StatelessWidget {
  const _KeybindRow({
    super.key,
    required this.index,
    required this.keybind,
    required this.mac,
    required this.recording,
    required this.onToggleRecording,
    required this.onStopRecording,
    required this.onAction,
    required this.onRecorded,
    required this.onRemove,
  });

  final int index;
  final CustomKeybind keybind;
  final bool mac;
  final bool recording;
  final VoidCallback onToggleRecording;
  final VoidCallback onStopRecording;
  final ValueChanged<String> onAction;
  final ValueChanged<CustomKeybind> onRecorded;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final chord = keybind.isRecorded
        ? HomeShortcutBinding.describeChord(
            keyLabel: keybind.keyLabel,
            control: keybind.control,
            shift: keybind.shift,
            alt: keybind.alt,
            mac: mac,
          )
        : null;
    final knownAction =
        HomeShortcut.values.any((s) => s.name == keybind.action)
        ? keybind.action
        : null;
    final dropdown = DropdownButtonFormField<String>(
      key: ValueKey('keybind-action-$index-${keybind.action}'),
      initialValue: knownAction,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Action',
        isDense: true,
      ),
      items: [
        for (final shortcut in HomeShortcut.values)
          DropdownMenuItem(
            value: shortcut.name,
            child: Text(
              homeShortcutLabel(shortcut),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) {
        if (value != null) onAction(value);
      },
    );
    final recordButton = _RecordButton(
      key: ValueKey('keybind-record-$index'),
      label: chord ?? 'Record keybind',
      recording: recording,
      onToggleRecording: onToggleRecording,
      onStopRecording: onStopRecording,
      onRecorded: (recorded) => onRecorded(
        keybind.copyWith(
          keyId: recorded.keyId,
          physicalKey: recorded.physicalKey,
          keyLabel: recorded.keyLabel,
          control: recorded.control,
          shift: recorded.shift,
          alt: recorded.alt,
        ),
      ),
    );
    final removeButton = IconButton(
      key: ValueKey('keybind-remove-$index'),
      tooltip: 'Remove',
      onPressed: onRemove,
      icon: Icon(Icons.close, color: colors.gray),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: dropdown),
                    removeButton,
                  ],
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: recordButton,
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Expanded(child: dropdown),
              const SizedBox(width: 12),
              SizedBox(width: 170, child: recordButton),
              removeButton,
            ],
          ),
        );
      },
    );
  }
}

/// A chord captured by [_RecordButton].
class _Chord {
  const _Chord({
    required this.keyId,
    required this.physicalKey,
    required this.keyLabel,
    required this.control,
    required this.shift,
    required this.alt,
  });
  final int keyId;
  final int physicalKey;
  final String keyLabel;
  final bool control;
  final bool shift;
  final bool alt;
}

/// "Record keybind": while recording, the first non-modifier key pressed
/// becomes the chord with whatever modifiers are held; Escape cancels. Key-down
/// events are consumed so the app's own shortcuts don't fire meanwhile.
class _RecordButton extends StatefulWidget {
  const _RecordButton({
    super.key,
    required this.recording,
    required this.onToggleRecording,
    required this.onStopRecording,
    required this.onRecorded,
    this.label,
    this.tooltip,
    this.compact = false,
  });

  final bool recording;
  final VoidCallback onToggleRecording;
  final VoidCallback onStopRecording;
  final ValueChanged<_Chord> onRecorded;
  final String? label;
  final String? tooltip;

  /// Icon only (the built-in rows), instead of a labelled button.
  final bool compact;

  @override
  State<_RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<_RecordButton> {
  bool _handlerRegistered = false;

  static final _modifierKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.meta,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.capsLock,
  };

  @override
  void initState() {
    super.initState();
    if (widget.recording) _attachHandler();
  }

  @override
  void didUpdateWidget(_RecordButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.recording && !oldWidget.recording) {
      _attachHandler();
    } else if (!widget.recording && oldWidget.recording) {
      _detachHandler();
    }
  }

  @override
  void dispose() {
    _detachHandler();
    super.dispose();
  }

  void _attachHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _detachHandler() {
    if (!_handlerRegistered) return;
    _handlerRegistered = false;
    HardwareKeyboard.instance.removeHandler(_onKey);
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    if (event is! KeyDownEvent) return true;
    final key = event.logicalKey;
    if (_modifierKeys.contains(key)) return true;
    if (key == LogicalKeyboardKey.escape) {
      _detachHandler();
      widget.onStopRecording();
      return true;
    }
    final mods = HardwareKeyboard.instance;
    _detachHandler();
    widget.onRecorded(
      _Chord(
        keyId: key.keyId,
        physicalKey: event.physicalKey.usbHidUsage,
        keyLabel: keybindKeyLabel(event),
        control: mods.isControlPressed || mods.isMetaPressed,
        shift: mods.isShiftPressed,
        alt: mods.isAltPressed,
      ),
    );
    widget.onStopRecording();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final icon = Icon(
      widget.recording ? Icons.fiber_manual_record : Icons.keyboard,
      size: widget.compact ? 18 : 16,
      color: widget.recording
          ? colors.red
          : (widget.compact ? colors.gray : null),
    );
    if (widget.compact) {
      return IconButton(
        tooltip: widget.recording
            ? 'Press a key… (Esc cancels)'
            : widget.tooltip,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        padding: EdgeInsets.zero,
        onPressed: widget.onToggleRecording,
        icon: icon,
      );
    }
    return OutlinedButton.icon(
      onPressed: widget.onToggleRecording,
      icon: icon,
      label: Text(
        widget.recording
            ? 'Press a key…'
            : (widget.label ?? 'Record keybind'),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// How a recorded key is shown: the character it types on the current
/// layout, else the key's name (arrows, Space, single printable logical key,
/// or release-safe physical key name for Ctrl-modified Windows keys).
String keybindKeyLabel(KeyEvent event) {
  final character = event.character?.trim() ?? '';
  if (character.isNotEmpty && character.runes.first >= 0x20) {
    return character.toUpperCase();
  }
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.arrowUp) return '↑';
  if (key == LogicalKeyboardKey.arrowDown) return '↓';
  if (key == LogicalKeyboardKey.arrowLeft) return '←';
  if (key == LogicalKeyboardKey.arrowRight) return '→';
  if (key == LogicalKeyboardKey.space) return 'Space';
  final logicalLabel = key.keyLabel.trim();
  if (logicalLabel.length == 1 && logicalLabel.runes.first >= 0x20) {
    return logicalLabel.toUpperCase();
  }
  // With Ctrl held, Windows reports a logical key without a printable label:
  // name the physical key instead (release-safe, unlike `debugName`).
  final physical = physicalKeyName(event.physicalKey.usbHidUsage);
  if (physical != null) return physical;
  if (logicalLabel.isNotEmpty && logicalLabel.runes.first >= 0x20) {
    return logicalLabel.toUpperCase();
  }
  return 'Key ${event.physicalKey.usbHidUsage.toRadixString(16)}';
}
