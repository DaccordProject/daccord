import 'package:accordkit/accordkit.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';

/// Maximum length of a ban reason in the dialog.
const int maxBanReasonLength = 512;

/// A confirmed ban, carrying an optional reason and how much of the member's
/// recent message history to delete along with them.
class BanRequest {
  const BanRequest({required this.deleteMessageSeconds, this.reason});

  /// How far back to purge the member's messages in this space, in seconds.
  /// `0` — the default — keeps their history.
  final int deleteMessageSeconds;

  /// Optional moderation reason shown in the ban list and audit log.
  final String? reason;

  /// The request body for `bans.create`. Omits `delete_message_seconds` when
  /// nothing is being purged and `reason` when blank, so a default ban against
  /// an older server looks exactly as it always did.
  Map<String, dynamic> toJson() {
    final trimmedReason = reason?.trim();
    return {
      if (deleteMessageSeconds > 0)
        'delete_message_seconds': deleteMessageSeconds,
      if (trimmedReason != null && trimmedReason.isNotEmpty)
        'reason': trimmedReason,
    };
  }
}

/// Extracts `deleted_message_count` from a ban response, or 0 when the server
/// did not report one (e.g. a server that predates message purging on ban).
int deletedMessageCountFromBanResult(RestResult result) {
  final data = result.data;
  if (data is! Map) return 0;
  return asInt(data['deleted_message_count']);
}

/// Formats the post-ban snackbar summary when messages were purged.
String banPurgeSummary(String memberName, int deletedCount) => deletedCount == 1
    ? 'Banned $memberName and deleted 1 message'
    : 'Banned $memberName and deleted $deletedCount messages';

/// The purge windows offered in the ban dialog, matching the reference client
/// (and Discord). The server clamps anything longer than 7 days.
const _windows = <(String, int)>[
  ("Don't delete any", 0),
  ('Previous hour', 3600),
  ('Previous 6 hours', 21600),
  ('Previous 12 hours', 43200),
  ('Previous 24 hours', 86400),
  ('Previous 3 days', 259200),
  ('Previous 7 days', 604800),
];

/// Shows the ban confirmation for [memberName], including an optional reason
/// field and the "delete message history" picker, and resolves to the chosen
/// [BanRequest] — or `null` if the moderator cancelled.
Future<BanRequest?> showBanDialog(
  BuildContext context, {
  required String memberName,
}) {
  return showDialog<BanRequest>(
    context: context,
    builder: (_) => _BanDialog(memberName: memberName),
  );
}

class _BanDialog extends StatefulWidget {
  const _BanDialog({required this.memberName});

  final String memberName;

  @override
  State<_BanDialog> createState() => _BanDialogState();
}

class _BanDialogState extends State<_BanDialog> {
  final _reason = TextEditingController();
  int _seconds = 0;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _confirm() {
    final trimmed = _reason.text.trim();
    Navigator.of(context).pop(
      BanRequest(
        deleteMessageSeconds: _seconds,
        reason: trimmed.isEmpty ? null : trimmed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return AlertDialog(
      title: const Text('Ban member'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.memberName} will be banned from the space and removed.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _reason,
            maxLength: maxBanReasonLength,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Reason (optional)',
              hintText: 'Reason for this ban',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Delete message history',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            initialValue: _seconds,
            isExpanded: true,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              for (final (label, value) in _windows)
                DropdownMenuItem(value: value, child: Text(label)),
            ],
            onChanged: (value) => setState(() => _seconds = value ?? _seconds),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _confirm,
          style: FilledButton.styleFrom(backgroundColor: colors.red),
          child: const Text('Ban'),
        ),
      ],
    );
  }
}
