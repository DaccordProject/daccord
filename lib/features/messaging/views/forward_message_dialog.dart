import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/controllers/dm_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/controllers/pending_uploads.dart';
import 'package:bonfire/features/messaging/controllers/private_chat_devices.dart';
import 'package:bonfire/features/messaging/utils/forward_message.dart';
import 'package:bonfire/features/messaging/utils/message_display.dart';
import 'package:bonfire/features/messaging/utils/send_cooldown.dart';
import 'package:bonfire/features/spaces/controllers/role_preview.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/external_url.dart';
import 'package:bonfire/shared/utils/in_app_links.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/responsive_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Asks where to forward [message] (a permitted channel of this space or a
/// direct message), with an optional comment, then posts it there: the text as
/// a quoted snapshot under a "Forwarded" line, its trusted non-encrypted files
/// re-uploaded.
///
/// Opens as a centered dialog on desktop layouts and as a keyboard-aware modal
/// bottom sheet on mobile layouts.
Future<void> showForwardMessageDialog(
  BuildContext context, {
  required AccordMessage message,
  required String authorName,
  required String sourceLabel,
  String? spaceId,
  @visibleForTesting http.Client? httpClient,
}) {
  if (shouldUseDesktopLayout(context)) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: dialogConstraints(
            dialogCtx,
            maxWidth: 460,
            maxHeight: 580,
          ),
          child: _ForwardMessageSheet(
            message: message,
            authorName: authorName,
            sourceLabel: sourceLabel,
            spaceId: spaceId,
            httpClient: httpClient,
            isDesktop: true,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
        ),
        child: _ForwardMessageSheet(
          message: message,
          authorName: authorName,
          sourceLabel: sourceLabel,
          spaceId: spaceId,
          httpClient: httpClient,
          isDesktop: false,
        ),
      ),
    ),
  );
}

class _ForwardMessageSheet extends ConsumerStatefulWidget {
  const _ForwardMessageSheet({
    required this.message,
    required this.authorName,
    required this.sourceLabel,
    required this.isDesktop,
    this.spaceId,
    this.httpClient,
  });

  final AccordMessage message;
  final String authorName;
  final String sourceLabel;
  final String? spaceId;
  final bool isDesktop;
  final http.Client? httpClient;

  @override
  ConsumerState<_ForwardMessageSheet> createState() =>
      _ForwardMessageSheetState();
}

class _ForwardMessageSheetState extends ConsumerState<_ForwardMessageSheet> {
  final _filter = TextEditingController();
  final _comment = TextEditingController();
  String? _selectedChannelId;
  bool _loadingDms = false;
  String? _dmLoadError;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDms());
  }

  @override
  void dispose() {
    _filter.dispose();
    _comment.dispose();
    super.dispose();
  }

  /// Direct messages are only fetched when the DM list was opened; load them
  /// here too so they can be picked.
  Future<void> _loadDms() async {
    if (!mounted || ref.readIsGuest()) return;
    final serverKey = ref.readActiveServerKey() ?? '';
    final client = ref.accordClient;
    if (client == null) return;
    if (ref.read(dmChannelsControllerProvider(serverKey)) != null) return;
    setState(() {
      _loadingDms = true;
      _dmLoadError = null;
    });
    final result = await client.users.listChannels();
    if (!mounted) return;
    final data = result.data;
    if (result.ok && data is List) {
      ref
          .read(dmChannelsControllerProvider(serverKey).notifier)
          .setChannels(data.whereType<AccordChannel>().toList());
      setState(() => _loadingDms = false);
    } else {
      setState(() {
        _loadingDms = false;
        _dmLoadError = result.errorMessageOr(
          'Could not load direct messages.',
        );
      });
    }
  }

  List<ForwardDestination> _allowedDestinations({
    required String serverKey,
    required bool isGuest,
    required bool privateChatBlocked,
  }) {
    final spaceId = widget.spaceId;
    final space = spaceId == null
        ? null
        : ref.watch(
            spacesControllerProvider.select(
              (s) => s?.firstWhereOrNull((sp) => sp.id == spaceId),
            ),
          );
    final spaceChannels = spaceId == null
        ? const <AccordChannel>[]
        : ref.watch(accordChannelsControllerProvider(serverKey, spaceId)) ??
              const <AccordChannel>[];
    final dmChannels =
        ref.watch(dmChannelsControllerProvider(serverKey)) ??
        const <AccordChannel>[];
    final users = ref.watch(accordUsersControllerProvider(serverKey));
    final currentUserId = ref.watchUserId() ?? '';
    final spacePerms = spaceId == null
        ? const <String>{}
        : ref.watchAccordPermissions(space, spaceId);
    final roles = space?.roles ?? const <AccordRole>[];
    final everyoneRoleId =
        roles.firstWhereOrNull((role) => role.position == 0)?.id ?? '';
    final preview = ref.watch(rolePreviewControllerProvider);
    final previewRoleId = preview?.spaceId == spaceId ? preview?.roleId : null;
    final members = spaceId == null
        ? null
        : ref.watch(accordMembersControllerProvider(serverKey, spaceId));
    final memberRoleIds = previewRoleId != null
        ? <String>{previewRoleId}
        : (members?[currentUserId]?.roles.toSet() ?? const <String>{});

    return buildForwardDestinations(
      message: widget.message,
      sourceSpaceId: spaceId,
      spaceChannels: spaceChannels,
      dmChannels: dmChannels,
      spacePermissions: spacePerms,
      everyoneRoleId: everyoneRoleId,
      memberRoleIds: memberRoleIds,
      currentUserId: previewRoleId != null ? '' : currentUserId,
      dmLabel: (dm) => dmChannelTitle(
        dm,
        currentUserId.isEmpty ? null : currentUserId,
        fallback: 'Direct message',
        users: users,
      ),
      isGuest: isGuest,
      privateChatBlocked: privateChatBlocked,
    );
  }

  Future<void> _forward(ForwardDestination destination) async {
    final serverKey = ref.readActiveServerKey() ?? '';
    final client = ref.accordClient;
    if (client == null) return;
    final isGuest = ref.readIsGuest();
    if (!isMessageForwardable(widget.message, isGuest: isGuest)) return;

    final message = widget.message;
    final resolvedText = accordMessageText(
      message,
      authorName: widget.authorName,
    );
    if (hasOnlyEncryptedAttachments(message, resolvedText: resolvedText)) {
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });

    final privateOnly = isEncryptedOrPrivateSource(
      message: message,
      sourceSpaceId: widget.spaceId,
    );
    final linkSpaceId = privateOnly ? null : widget.spaceId;
    final content = forwardedMessageContent(
      original: resolvedText,
      authorName: widget.authorName,
      sourceLabel: widget.sourceLabel,
      link: linkSpaceId == null
          ? null
          : messageLink(
              spaceId: linkSpaceId,
              channelId: message.channelId,
              messageId: message.id,
            ),
      comment: _comment.text,
    );

    // Re-upload trusted non-encrypted files; end-to-end encrypted files stay
    // where they are (their bytes are ciphertext for the original conversation
    // only), and untrusted URLs are never fetched automatically.
    final files = <Map<String, dynamic>>[];
    var skippedEncrypted = 0;
    var skippedFailed = 0;
    final cdnUrl = ref.readCdnUrl();
    for (final attachment in message.attachments) {
      if (attachment.encryption != null) {
        skippedEncrypted++;
        continue;
      }
      final decision = classifyMessageMediaUrl(
        attachment.url,
        trustedBaseUrl: cdnUrl,
      );
      if (decision.disposition != MessageMediaUrlDisposition.trusted ||
          decision.uri == null) {
        skippedFailed++;
        continue;
      }
      try {
        final uri = decision.uri!;
        final response = widget.httpClient != null
            ? await widget.httpClient!.get(uri)
            : await http.get(uri);
        if (response.statusCode != 200) {
          skippedFailed++;
          continue;
        }
        files.add({
          'filename': attachment.filename,
          'content': response.bodyBytes,
          'content_type': attachment.contentType ?? 'application/octet-stream',
        });
      } catch (_) {
        skippedFailed++;
      }
    }

    // Enforce the sticky client-side encryption policy for private DM targets,
    // even if that DM was never opened in MessagePane during this session.
    if (destination.isPrivate) {
      client.messages.requireEncryptionFor(destination.channelId);
    }

    final payload = <String, dynamic>{'content': content.trim()};
    final result = files.isEmpty
        ? await client.messages.create(destination.channelId, payload)
        : await client.messages.createWithAttachments(
            destination.channelId,
            payload,
            files,
          );
    if (!mounted) return;
    if (!result.ok) {
      final failure = SendFailure.fromResult(
        result,
        'Failed to forward message.',
      );
      setState(() {
        _sending = false;
        _error = failure.message;
      });
      return;
    }

    AccordMessage? sent;
    final data = result.data;
    if (data is AccordMessage) {
      sent = data;
    } else if (data is AccordMessageUpload) {
      sent = data.message;
      if (data.hasPendingAttachments) {
        ref
            .read(pendingUploadsControllerProvider(serverKey).notifier)
            .track(data.message, data.pendingAttachmentIds, client: client);
      }
    }
    if (sent != null) {
      if (activeMessageChannels.contains((
        serverKey: serverKey,
        channelId: destination.channelId,
      ))) {
        ref
            .read(
              accordMessagesControllerProvider(
                serverKey,
                destination.channelId,
              ).notifier,
            )
            .addMessage(sent);
      }
      if (destination.isPrivate) {
        ref
            .read(dmChannelsControllerProvider(serverKey).notifier)
            .applyMessage(sent);
      }
    }

    final skippedTotal = skippedEncrypted + skippedFailed;
    final String snack;
    if (skippedTotal == 0) {
      snack = 'Message forwarded';
    } else if (skippedEncrypted == skippedTotal) {
      snack =
          'Message forwarded ($skippedEncrypted encrypted '
          'file${skippedEncrypted == 1 ? '' : 's'} not forwarded)';
    } else {
      snack =
          'Message forwarded ($skippedTotal '
          'file${skippedTotal == 1 ? '' : 's'} could not be forwarded)';
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text(snack)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final serverKey = ref.watchActiveServerKey() ?? '';
    final isGuest = ref.watchIsGuest();
    final encryption = ref.watch(privateChatEncryptionProvider);
    final setup = ref.watch(privateChatSetupProvider).value;
    final privateBlocker = privateChatForwardBlocker(
      encryption: encryption,
      setup: setup,
    );
    final privateOnly = isEncryptedOrPrivateSource(
      message: widget.message,
      sourceSpaceId: widget.spaceId,
    );
    final resolvedText = accordMessageText(
      widget.message,
      authorName: widget.authorName,
    );
    final encryptedAttachmentCount = widget.message.attachments
        .where((a) => a.encryption != null)
        .length;
    final onlyEncryptedAttachments = hasOnlyEncryptedAttachments(
      widget.message,
      resolvedText: resolvedText,
    );

    final allDestinations = _allowedDestinations(
      serverKey: serverKey,
      isGuest: isGuest,
      privateChatBlocked: privateBlocker != null,
    );
    final query = _filter.text.trim().toLowerCase();
    final visibleDestinations = query.isEmpty
        ? allDestinations
        : allDestinations
              .where((d) => d.label.toLowerCase().contains(query))
              .toList();
    final selected = allDestinations.firstWhereOrNull(
      (d) => d.channelId == _selectedChannelId,
    );
    final canSubmit =
        !_sending &&
        !onlyEncryptedAttachments &&
        isMessageForwardable(widget.message, isGuest: isGuest);

    final String emptyMessage;
    if (privateOnly && privateBlocker != null) {
      emptyMessage = privateBlocker;
    } else if (query.isNotEmpty) {
      emptyMessage = 'No matching destination';
    } else if (privateOnly) {
      emptyMessage =
          _dmLoadError ?? 'No private chats available to forward to.';
    } else {
      emptyMessage = 'No channels or direct messages you can send to.';
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        widget.isDesktop ? 20 : 12,
        20,
        widget.isDesktop ? 16 : 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.isDesktop)
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: colors.gray.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          Text('Forward message', style: theme.textTheme.titleLarge),
          if (privateOnly) ...[
            const SizedBox(height: 8),
            _NoticeRow(
              icon: Icons.lock_outline,
              color: colors.dirtyWhite,
              text:
                  'End-to-end encrypted — can only be forwarded to private chats.',
            ),
          ],
          if (onlyEncryptedAttachments) ...[
            const SizedBox(height: 6),
            _NoticeRow(
              icon: Icons.info_outline,
              color: colors.red,
              text:
                  'This message only contains encrypted attachments, which cannot be forwarded.',
            ),
          ] else if (encryptedAttachmentCount > 0) ...[
            const SizedBox(height: 6),
            _NoticeRow(
              icon: Icons.info_outline,
              color: colors.gray,
              text:
                  '$encryptedAttachmentCount encrypted '
                  'file${encryptedAttachmentCount == 1 ? '' : 's'} '
                  'will not be forwarded.',
            ),
          ],
          if (!privateOnly && privateBlocker != null) ...[
            const SizedBox(height: 6),
            _NoticeRow(
              icon: Icons.lock_clock_outlined,
              color: colors.gray,
              text: 'Direct messages unavailable: $privateBlocker',
            ),
          ],
          if (!privateOnly && _dmLoadError != null) ...[
            const SizedBox(height: 6),
            _NoticeRow(
              icon: Icons.warning_amber_outlined,
              color: colors.gray,
              text: _dmLoadError!,
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('forward-filter'),
            controller: _filter,
            autofocus: widget.isDesktop,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search channels and direct messages',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: _loadingDms && visibleDestinations.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : visibleDestinations.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 24,
                      ),
                      child: Center(
                        child: Text(
                          emptyMessage,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.gray),
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: visibleDestinations.length,
                      itemBuilder: (context, index) {
                        final destination = visibleDestinations[index];
                        final isSelected =
                            selected?.channelId == destination.channelId;
                        final icon = destination.isPrivate
                            ? Icons.lock_outline
                            : destination.isAnnouncement
                            ? Icons.campaign_outlined
                            : Icons.tag;
                        return ListTile(
                          key: ValueKey('forward-to-${destination.channelId}'),
                          dense: true,
                          leading: Icon(icon, size: 18),
                          title: Text(
                            destination.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                          selected: isSelected,
                          trailing: isSelected
                              ? Icon(Icons.check, color: colors.primary)
                              : null,
                          onTap: _sending
                              ? null
                              : () => setState(
                                  () =>
                                      _selectedChannelId = destination.channelId,
                                ),
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('forward-comment'),
            controller: _comment,
            enabled: !_sending && !onlyEncryptedAttachments,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(
              hintText: 'Add a message (optional)',
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: colors.red)),
            ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _sending ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('forward-send'),
                onPressed: canSubmit && selected != null
                    ? () => _forward(selected)
                    : null,
                child: _sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Forward'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NoticeRow extends StatelessWidget {
  const _NoticeRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
