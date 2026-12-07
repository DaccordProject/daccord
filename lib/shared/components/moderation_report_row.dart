import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/spaces/utils/message_time.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/shared/components/user_avatar.dart';
import 'package:bonfire/shared/utils/ban_dialog.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Status filters shared by the per-space and instance-wide report queues.
const moderationReportStatuses = <({String label, String? value})>[
  (label: 'Pending', value: 'pending'),
  (label: 'All', value: null),
  (label: 'Actioned', value: 'actioned'),
  (label: 'Dismissed', value: 'dismissed'),
];

/// What a [ModerationReportRow] button asks for.
enum ModerationReportAction { dismiss, resolve, deleteMessage, kick, ban }

/// Resolved target context carried from [ModerationReportRow] to the action
/// handler so message reports can fall back to the fetched message's author for
/// Kick/Ban and confirmation dialogs can name the target user.
class ModerationReportResolution {
  const ModerationReportResolution({
    this.targetUserId,
    this.targetUserName,
    this.message,
  });

  /// Effective user ID to kick or ban: `report.reportedUserId` when present,
  /// otherwise the fetched message's `authorId`.
  final String? targetUserId;

  /// Human-readable display label for [targetUserId], or null when unresolved.
  final String? targetUserName;

  /// The fetched reported message, when this is a message report and the fetch
  /// succeeded.
  final AccordMessage? message;
}

/// Callback invoked when a moderator triggers an action on a report row.
typedef ModerationReportActionCallback =
    void Function(
      AccordReport report,
      ModerationReportAction action,
      ModerationReportResolution resolved,
    );

/// Carries out [action] on [report] in [spaceId] for a report queue.
///
/// Kick and message deletion are confirmed (ban asks for its options) before
/// their request, which [onBusy] brackets; a successful action then marks the
/// report `actioned`. Failures go to [onError] and [onResolved] receives the
/// new `(status, actionTaken)` once the report is resolved. Nothing is reported
/// after [context] unmounts.
///
/// When [spaceId] is empty (a space-less / DM report) or [useAdminEndpoint] is
/// true, resolving routes to `PATCH /admin/reports/{id}` instead of the
/// space-scoped endpoint.
Future<void> runModerationReportAction(
  BuildContext context,
  AccordClient client, {
  required String spaceId,
  required AccordReport report,
  required ModerationReportAction action,
  required ValueChanged<bool> onBusy,
  required ValueChanged<String> onError,
  required void Function(String status, String? actionTaken) onResolved,
  bool useAdminEndpoint = false,
  String? targetUserId,
  String? targetUserName,
}) async {
  Future<void> resolve(String status, String? actionTaken) async {
    if (report.id.isEmpty) return;
    final body = <String, dynamic>{
      'status': status,
      if (actionTaken != null) 'action_taken': actionTaken,
    };
    final result = (useAdminEndpoint || spaceId.isEmpty)
        ? await client.reports.resolveAny(report.id, body)
        : await client.reports.resolve(spaceId, report.id, body);
    if (!context.mounted) return;
    if (result.ok) {
      onResolved(status, actionTaken);
    } else {
      onError(result.errorOr('Failed to resolve'));
    }
  }

  final userId = (targetUserId != null && targetUserId.isNotEmpty)
      ? targetUserId
      : report.reportedUserId;
  final trimmedName = targetUserName?.trim() ?? '';
  final banMemberName = trimmedName.isNotEmpty
      ? trimmedName
      : 'The reported member';
  final channelId = report.channelId;
  final Future<RestResult> Function() request;
  final String actionTaken;
  final String failure;
  BanRequest? banRequest;
  switch (action) {
    case ModerationReportAction.dismiss:
      onBusy(true);
      try {
        await resolve('dismissed', null);
      } finally {
        if (context.mounted) onBusy(false);
      }
      return;
    case ModerationReportAction.resolve:
      onBusy(true);
      try {
        await resolve('actioned', 'none');
      } finally {
        if (context.mounted) onBusy(false);
      }
      return;
    case ModerationReportAction.deleteMessage:
      if (channelId == null || channelId.isEmpty || report.targetId.isEmpty) {
        return;
      }
      final ok = await showConfirmDialog(
        context,
        title: 'Delete message',
        message: 'Delete the reported message and action this report?',
        confirmLabel: 'Delete',
        danger: true,
      );
      if (ok != true) return;
      request = () => client.messages.delete(channelId, report.targetId);
      actionTaken = 'delete_message';
      failure = 'Failed to delete message';
    case ModerationReportAction.kick:
      if (spaceId.isEmpty || userId == null || userId.isEmpty) return;
      final targetLabel = trimmedName.isNotEmpty
          ? trimmedName
          : 'the reported member';
      final ok = await showConfirmDialog(
        context,
        title: 'Kick member',
        message: 'Kick $targetLabel and action this report?',
        confirmLabel: 'Kick',
        danger: true,
      );
      if (ok != true) return;
      request = () => client.members.kick(spaceId, userId);
      actionTaken = 'kick_member';
      failure = 'Failed to kick';
    case ModerationReportAction.ban:
      if (spaceId.isEmpty || userId == null || userId.isEmpty) return;
      final ban = await showBanDialog(context, memberName: banMemberName);
      if (ban == null) return;
      banRequest = ban;
      request = () => client.bans.create(spaceId, userId, data: ban.toJson());
      actionTaken = 'ban_member';
      failure = 'Failed to ban';
  }
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  onBusy(true);
  try {
    final result = await request();
    if (!context.mounted) return;
    if (result.ok) {
      if (banRequest != null && banRequest.deleteMessageSeconds > 0) {
        final count = deletedMessageCountFromBanResult(result);
        messenger?.showSnackBar(
          SnackBar(content: Text(banPurgeSummary(banMemberName, count))),
        );
      }
      await resolve('actioned', actionTaken);
    } else {
      onError(result.errorOr(failure));
    }
  } finally {
    if (context.mounted) onBusy(false);
  }
}

enum _MessageFetchState { idle, loading, loaded, unavailable }

String _formatUserLabel(AccordUser? user) {
  if (user == null) return 'Unknown';
  final display = user.displayName?.trim() ?? '';
  final username = user.username.trim();
  if (display.isNotEmpty &&
      username.isNotEmpty &&
      display.toLowerCase() != username.toLowerCase()) {
    return '$display (@$username)';
  }
  return accordUserName(user);
}

String? _mediaSummary(AccordMessage message) {
  final parts = <String>[];
  if (message.attachments.isNotEmpty) {
    final n = message.attachments.length;
    parts.add(n == 1 ? '1 attachment' : '$n attachments');
  }
  if (message.embeds.isNotEmpty) {
    final n = message.embeds.length;
    parts.add(n == 1 ? '1 embed' : '$n embeds');
  }
  if (message.stickers.isNotEmpty) {
    final n = message.stickers.length;
    parts.add(n == 1 ? '1 sticker' : '$n stickers');
  }
  if (message.poll != null) {
    parts.add('Poll');
  }
  return parts.isEmpty ? null : parts.join(' · ');
}

({String text, bool muted, String? mediaSummary}) _messagePreview(
  AccordMessage message,
) {
  if (message.encryptionError != null ||
      message.content.startsWith('daccord-e2ee:')) {
    return (
      text: 'Encrypted message (cannot preview)',
      muted: true,
      mediaSummary: null,
    );
  }
  final summary = _mediaSummary(message);
  final content = message.content.trim();
  if (content.isNotEmpty) {
    return (text: content, muted: false, mediaSummary: summary);
  }
  if (summary != null) {
    return (text: summary, muted: true, mediaSummary: null);
  }
  return (text: '(empty message)', muted: true, mediaSummary: null);
}

/// Shared presentation and actions for one moderation report.
///
/// Resolves the reported message (for message reports), the message author /
/// reported user, and the reporter so moderators can verify what they are
/// acting on. Falls back to the fetched message's author for Kick/Ban when the
/// server payload omits `reported_user_id`.
class ModerationReportRow extends ConsumerStatefulWidget {
  const ModerationReportRow({
    super.key,
    required this.report,
    required this.busy,
    required this.onAction,
    this.spaceName,
    this.canDeleteMessage = true,
    this.canKick = true,
    this.canBan = true,
  });

  final AccordReport report;
  final bool busy;
  final ModerationReportActionCallback onAction;
  final bool canDeleteMessage;
  final bool canKick;
  final bool canBan;

  /// Optional space name shown in instance-wide views when the report belongs
  /// to a known space. Space-less reports always display "Direct message".
  final String? spaceName;

  @override
  ConsumerState<ModerationReportRow> createState() =>
      _ModerationReportRowState();
}

class _ModerationReportRowState extends ConsumerState<ModerationReportRow> {
  _MessageFetchState _messageState = _MessageFetchState.idle;
  AccordMessage? _message;
  int _fetchEpoch = 0;

  bool get _isMessageReport => widget.report.targetType.contains('message');

  String? get _effectiveReportedUserId {
    final direct = widget.report.reportedUserId;
    if (direct != null && direct.isNotEmpty) return direct;
    final authorId = _message?.authorId;
    if (authorId != null && authorId.isNotEmpty) return authorId;
    return null;
  }

  @override
  void initState() {
    super.initState();
    _startMessageFetch();
  }

  @override
  void didUpdateWidget(covariant ModerationReportRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report.id != widget.report.id ||
        oldWidget.report.targetType != widget.report.targetType ||
        oldWidget.report.channelId != widget.report.channelId ||
        oldWidget.report.targetId != widget.report.targetId) {
      _startMessageFetch();
    }
  }

  void _startMessageFetch() {
    final epoch = ++_fetchEpoch;
    _message = null;
    if (!_isMessageReport) {
      _messageState = _MessageFetchState.idle;
      return;
    }
    final channelId = widget.report.channelId;
    final messageId = widget.report.targetId;
    final client = ref.accordClient;
    if (channelId == null ||
        channelId.isEmpty ||
        messageId.isEmpty ||
        client == null) {
      _messageState = _MessageFetchState.unavailable;
      return;
    }
    _messageState = _MessageFetchState.loading;
    unawaited(_fetchMessage(client, channelId, messageId, epoch));
  }

  Future<void> _fetchMessage(
    AccordClient client,
    String channelId,
    String messageId,
    int epoch,
  ) async {
    try {
      final result = await client.messages.fetch(channelId, messageId);
      if (!mounted || epoch != _fetchEpoch) return;
      if (result.ok && result.data is AccordMessage) {
        setState(() {
          _message = result.data as AccordMessage;
          _messageState = _MessageFetchState.loaded;
        });
      } else {
        setState(() {
          _message = null;
          _messageState = _MessageFetchState.unavailable;
        });
      }
    } catch (_) {
      if (!mounted || epoch != _fetchEpoch) return;
      setState(() {
        _message = null;
        _messageState = _MessageFetchState.unavailable;
      });
    }
  }

  AccordUser? _watchUser(
    String serverKey,
    AccordUsersController notifier,
    String? userId,
  ) {
    if (userId == null || userId.isEmpty) return null;
    final user = ref.watch(
      accordUsersControllerProvider(serverKey).select((m) => m[userId]),
    );
    if (user == null) notifier.ensure(userId);
    return user;
  }

  VoidCallback? _on(
    ModerationReportAction action,
    ModerationReportResolution resolved,
  ) => widget.busy ? null : () => widget.onAction(widget.report, action, resolved);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final serverKey = ref.watchActiveServerKey() ?? '';
    final cdnUrl = ref.watchCdnUrl();
    final usersNotifier = ref.read(
      accordUsersControllerProvider(serverKey).notifier,
    );

    final report = widget.report;
    final category = AccordReportCategory.labelFor(report.category);
    final categoryLabel = category.isEmpty ? 'report' : category;
    final description = report.description ?? '';
    final isDirect = report.spaceId.isEmpty;
    final hasSpace = !isDirect;
    final createdLabel = messageTimeFromIso(report.createdAt);
    final statusLabel = switch (report.status) {
      'actioned' => 'Actioned',
      'dismissed' => 'Dismissed',
      _ => null,
    };

    final reporterUser = _watchUser(
      serverKey,
      usersNotifier,
      report.reporterId,
    );
    final effectiveReportedUserId = _effectiveReportedUserId;
    final reportedUser = _watchUser(
      serverKey,
      usersNotifier,
      effectiveReportedUserId,
    );
    final messageAuthorId = _message?.authorId;
    final messageAuthorUser =
        (messageAuthorId != null &&
            messageAuthorId.isNotEmpty &&
            messageAuthorId != effectiveReportedUserId)
        ? _watchUser(serverKey, usersNotifier, messageAuthorId)
        : reportedUser;

    final resolvedTargetName = reportedUser == null
        ? null
        : _formatUserLabel(reportedUser);
    final resolution = ModerationReportResolution(
      targetUserId: effectiveReportedUserId,
      targetUserName: resolvedTargetName == 'Unknown'
          ? null
          : resolvedTargetName,
      message: _message,
    );

    final showDeleteMessage = widget.canDeleteMessage && _isMessageReport;
    final deleteMessageEnabled =
        showDeleteMessage &&
        _messageState == _MessageFetchState.loaded &&
        report.channelId != null &&
        report.channelId!.isNotEmpty &&
        report.targetId.isNotEmpty;

    final showTargetCard = _isMessageReport || effectiveReportedUserId != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.flag_outlined, size: 16, color: colors.red),
            Text(categoryLabel, style: theme.textTheme.titleSmall),
            Text(
              '· ${report.targetType}',
              style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
            ),
            if (isDirect)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: colors.darkGray.withValues(alpha: 0.6),
                  ),
                ),
                child: Text(
                  'Direct message',
                  style: theme.textTheme.labelSmall!.copyWith(
                    color: colors.dirtyWhite,
                  ),
                ),
              )
            else if (widget.spaceName != null && widget.spaceName!.isNotEmpty)
              Text(
                '· ${widget.spaceName}',
                style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
              ),
            if (statusLabel != null)
              Text(
                '· $statusLabel',
                style: theme.textTheme.bodySmall!.copyWith(
                  color: report.status == 'actioned'
                      ? colors.green
                      : colors.gray,
                ),
              ),
            if (createdLabel.isNotEmpty)
              Text(
                '· $createdLabel',
                style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
              ),
          ],
        ),
        if (report.reporterId.isNotEmpty) ...[
          const SizedBox(height: 6),
          _ReporterLine(user: reporterUser, cdnUrl: cdnUrl),
        ],
        if (showTargetCard) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.darkGray.withValues(alpha: 0.5)),
            ),
            child: _isMessageReport
                ? _MessagePreviewCard(
                    state: _messageState,
                    message: _message,
                    authorUser: messageAuthorUser,
                    reportedUser: reportedUser,
                    effectiveReportedUserId: effectiveReportedUserId,
                    cdnUrl: cdnUrl,
                  )
                : _ReportedUserRow(user: reportedUser, cdnUrl: cdnUrl),
          ),
        ],
        if (description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(description, style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (showDeleteMessage)
              TextButton.icon(
                onPressed: deleteMessageEnabled
                    ? _on(ModerationReportAction.deleteMessage, resolution)
                    : null,
                icon: const Icon(Icons.delete_outline, size: 16),
                label: const Text('Delete msg'),
              ),
            if (hasSpace && effectiveReportedUserId != null && widget.canKick)
              TextButton.icon(
                onPressed: _on(ModerationReportAction.kick, resolution),
                icon: const Icon(Icons.exit_to_app, size: 16),
                label: const Text('Kick'),
              ),
            if (hasSpace && effectiveReportedUserId != null && widget.canBan)
              TextButton.icon(
                onPressed: _on(ModerationReportAction.ban, resolution),
                style: TextButton.styleFrom(foregroundColor: colors.red),
                icon: const Icon(Icons.gavel, size: 16),
                label: const Text('Ban'),
              ),
            TextButton(
              onPressed: _on(ModerationReportAction.dismiss, resolution),
              child: const Text('Dismiss'),
            ),
            FilledButton(
              onPressed: _on(ModerationReportAction.resolve, resolution),
              child: const Text('Resolve'),
            ),
          ],
        ),
      ],
    );
  }
}

class _ReporterLine extends StatelessWidget {
  const _ReporterLine({required this.user, required this.cdnUrl});

  final AccordUser? user;
  final String? cdnUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final name = _formatUserLabel(user);
    return Row(
      children: [
        Text(
          'Reported by',
          style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
        ),
        const SizedBox(width: 6),
        UserAvatar(
          name,
          imageUrl: accordAvatarUrl(user, cdnUrl),
          radius: 10,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            name,
            style: theme.textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _ReportedUserRow extends StatelessWidget {
  const _ReportedUserRow({required this.user, required this.cdnUrl});

  final AccordUser? user;
  final String? cdnUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final name = _formatUserLabel(user);
    return Row(
      children: [
        UserAvatar(
          name,
          imageUrl: accordAvatarUrl(user, cdnUrl),
          radius: 14,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reported user',
                style: theme.textTheme.labelSmall!.copyWith(color: colors.gray),
              ),
              Text(
                name,
                style: theme.textTheme.titleSmall,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MessagePreviewCard extends StatelessWidget {
  const _MessagePreviewCard({
    required this.state,
    required this.message,
    required this.authorUser,
    required this.reportedUser,
    required this.effectiveReportedUserId,
    required this.cdnUrl,
  });

  final _MessageFetchState state;
  final AccordMessage? message;
  final AccordUser? authorUser;
  final AccordUser? reportedUser;
  final String? effectiveReportedUserId;
  final String? cdnUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);

    switch (state) {
      case _MessageFetchState.idle:
      case _MessageFetchState.loading:
        return Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text(
              'Loading message…',
              style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
            ),
          ],
        );
      case _MessageFetchState.unavailable:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline, size: 16, color: colors.gray),
                const SizedBox(width: 6),
                Text(
                  'Message unavailable',
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: colors.gray,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
            if (effectiveReportedUserId != null) ...[
              const SizedBox(height: 8),
              _ReportedUserRow(user: reportedUser, cdnUrl: cdnUrl),
            ],
          ],
        );
      case _MessageFetchState.loaded:
        final msg = message!;
        final webhookName = msg.webhookAuthorName?.trim() ?? '';
        final authorName = webhookName.isNotEmpty
            ? webhookName
            : _formatUserLabel(authorUser);
        final authorAvatarUrl = webhookName.isNotEmpty &&
                msg.webhookAuthorAvatar != null &&
                msg.webhookAuthorAvatar!.isNotEmpty
            ? AccordCDN.resolvePath(msg.webhookAuthorAvatar!, cdnUrl: cdnUrl ?? '')
            : accordAvatarUrl(authorUser, cdnUrl);
        final msgTime = messageTimeFromIso(msg.timestamp);
        final preview = _messagePreview(msg);
        final showSeparateReportedUser =
            effectiveReportedUserId != null &&
            msg.authorId.isNotEmpty &&
            effectiveReportedUserId != msg.authorId;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                UserAvatar(authorName, imageUrl: authorAvatarUrl, radius: 12),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    authorName,
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (msgTime.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    msgTime,
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: colors.gray,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              preview.text,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: preview.muted
                  ? theme.textTheme.bodySmall!.copyWith(
                      color: colors.gray,
                      fontStyle: FontStyle.italic,
                    )
                  : theme.textTheme.bodyMedium,
            ),
            if (preview.mediaSummary != null) ...[
              const SizedBox(height: 4),
              Text(
                preview.mediaSummary!,
                style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
              ),
            ],
            if (showSeparateReportedUser) ...[
              const SizedBox(height: 8),
              _ReportedUserRow(user: reportedUser, cdnUrl: cdnUrl),
            ],
          ],
        );
    }
  }
}
