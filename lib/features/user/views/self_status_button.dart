import 'package:accordkit/accordkit.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/features/events/controllers/presence.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The statuses a user can set for themselves.
const _statusOptions = <({String value, String label, IconData icon})>[
  (value: 'online', label: 'Online', icon: Icons.circle),
  (value: 'idle', label: 'Idle', icon: Icons.nightlight_round),
  (value: 'dnd', label: 'Do Not Disturb', icon: Icons.remove_circle),
  (value: 'invisible', label: 'Invisible', icon: Icons.circle_outlined),
];

/// A presence dot the user can tap to change their own status. Sends the new
/// status over the gateway and optimistically updates the local presence cache
/// so the dot reflects the choice immediately.
class SelfStatusButton extends ConsumerWidget {
  const SelfStatusButton({super.key, this.child, this.extras = const []});

  /// Optional trigger widget replacing the bare status dot (e.g. avatar and
  /// name in the user panel).
  final Widget? child;

  /// Extra menu entries shown below the status actions (e.g. switch account,
  /// log out).
  final List<SelfStatusExtra> extras;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final userId = ref.watchUserId();
    final status = ref.watch(
      activePresencesProvider.select(
        (p) => userId == null ? 'offline' : accordPresenceStatus(p, userId),
      ),
    );
    final customStatus = ref.watch(
      activePresencesProvider.select(
        (p) => userId == null ? null : accordCustomStatus(p, userId),
      ),
    );
    final dotColor = accordPresenceColor(status) ?? colors.gray;

    return PopupMenuButton<String>(
      tooltip: customStatus ?? 'Set status',
      onSelected: (value) {
        if (value.startsWith(_extraPrefix)) {
          extras[int.parse(value.substring(_extraPrefix.length))].onSelected();
          return;
        }
        switch (value) {
          case _customValue:
            _showCustomStatusDialog(context, ref, userId, status, customStatus);
          case _clearCustomValue:
            _setCustomStatus(ref, userId, status, '');
          default:
            _setStatus(ref, userId, value);
        }
      },
      itemBuilder: (context) => [
        for (final option in _statusOptions)
          PopupMenuItem(
            value: option.value,
            child: Row(
              children: [
                Icon(
                  option.icon,
                  size: 14,
                  color: accordPresenceColor(option.value) ?? colors.gray,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    option.label,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _customValue,
          child: Row(
            children: [
              Icon(Icons.edit_note, size: 16, color: colors.gray),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  customStatus == null ? 'Set custom status' : 'Edit status',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (customStatus != null)
          PopupMenuItem(
            value: _clearCustomValue,
            child: Row(
              children: [
                Icon(Icons.clear, size: 16, color: colors.gray),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Clear custom status',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        if (extras.isNotEmpty) const PopupMenuDivider(),
        for (var i = 0; i < extras.length; i++)
          PopupMenuItem(
            value: '$_extraPrefix$i',
            child: Row(
              children: [
                Icon(
                  extras[i].icon,
                  size: 16,
                  color: extras[i].destructive ? colors.red : colors.gray,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    extras[i].label,
                    overflow: TextOverflow.ellipsis,
                    style: extras[i].destructive
                        ? TextStyle(color: colors.red)
                        : null,
                  ),
                ),
              ],
            ),
          ),
      ],
      icon: child == null
          ? Icon(Icons.circle, size: 16, color: dotColor)
          : null,
      child: child,
    );
  }

  static const String _extraPrefix = '__extra__';
  static const String _customValue = '__custom__';
  static const String _clearCustomValue = '__clear_custom__';

  Future<void> _showCustomStatusDialog(
    BuildContext context,
    WidgetRef ref,
    String? userId,
    String status,
    String? current,
  ) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _CustomStatusDialog(initial: current ?? ''),
    );
    if (result == null) return; // cancelled
    _setCustomStatus(ref, userId, status, result);
  }

  /// Sends the custom status as the presence `activity` name (empty clears it)
  /// and optimistically updates the local presence cache.
  void _setCustomStatus(
    WidgetRef ref,
    String? userId,
    String status,
    String text,
  ) {
    final client = ref.accordClient;
    if (client == null) return;
    final trimmed = text.trim();
    client.gateway.updatePresence(
      status,
      activity: trimmed.isEmpty
          ? const {}
          : {'name': trimmed, 'type': 'custom'},
    );
    if (userId != null) {
      activePresenceNotifier(ref)?.upsert(
        AccordPresence(
          userId: userId,
          status: status,
          activities: trimmed.isEmpty
              ? []
              : [AccordActivity(name: trimmed, type: 'custom')],
        ),
      );
    }
  }

  void _setStatus(WidgetRef ref, String? userId, String status) {
    final client = ref.accordClient;
    if (client == null) return;
    // Preserve any custom status when only the status dot changes.
    final custom = userId == null
        ? null
        : accordCustomStatus(ref.read(activePresencesProvider), userId);
    client.gateway.updatePresence(
      status,
      activity: custom == null ? const {} : {'name': custom, 'type': 'custom'},
    );
    if (userId != null) {
      activePresenceNotifier(ref)?.upsert(
        AccordPresence(
          userId: userId,
          status: status,
          activities: custom == null
              ? []
              : [AccordActivity(name: custom, type: 'custom')],
        ),
      );
    }
  }
}

/// Dialog to enter a custom status: an optional emoji prefix plus text. Returns
/// the composed status string ("😀 text" or "text"), or empty to clear.
class _CustomStatusDialog extends StatefulWidget {
  const _CustomStatusDialog({required this.initial});

  final String initial;

  @override
  State<_CustomStatusDialog> createState() => _CustomStatusDialogState();
}

class _CustomStatusDialogState extends State<_CustomStatusDialog> {
  late final TextEditingController _emoji;
  late final TextEditingController _text;

  @override
  void initState() {
    super.initState();
    // Split a leading emoji (non-alphanumeric first token) from the text.
    final initial = widget.initial.trim();
    final match = RegExp(r'^(\S+)\s+(.*)$').firstMatch(initial);
    if (match != null && _looksLikeEmoji(match.group(1)!)) {
      _emoji = TextEditingController(text: match.group(1));
      _text = TextEditingController(text: match.group(2));
    } else {
      _emoji = TextEditingController();
      _text = TextEditingController(text: initial);
    }
  }

  static bool _looksLikeEmoji(String s) =>
      s.isNotEmpty && !RegExp(r'[A-Za-z0-9]').hasMatch(s);

  @override
  void dispose() {
    _emoji.dispose();
    _text.dispose();
    super.dispose();
  }

  String get _composed {
    final e = _emoji.text.trim();
    final t = _text.text.trim();
    if (e.isEmpty) return t;
    if (t.isEmpty) return e;
    return '$e $t';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Set custom status'),
      content: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: TextField(
              controller: _emoji,
              textAlign: TextAlign.center,
              maxLength: 8,
              decoration: const InputDecoration(
                labelText: 'Emoji',
                counterText: '',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _text,
              autofocus: true,
              maxLength: 128,
              decoration: const InputDecoration(
                labelText: 'Status',
                hintText: "What's on your mind?",
              ),
              onSubmitted: (_) => Navigator.of(context).pop(_composed),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (widget.initial.trim().isNotEmpty)
          TextButton(
            onPressed: () => Navigator.of(context).pop(''),
            child: const Text('Clear'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_composed),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// An extra entry shown at the bottom of the [SelfStatusButton] menu.
class SelfStatusExtra {
  const SelfStatusExtra({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.destructive = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onSelected;
  final bool destructive;
}
