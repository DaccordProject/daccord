import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/member/views/accord_member_avatar.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/components/dialog_title_bar.dart';
import 'package:bonfire/shared/components/image_crop_dialog.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/responsive_dialog.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/text_prompt_dialog.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Maximum webhook display name length accepted by the server.
const int maxWebhookNameLength = 80;

/// Channel types a webhook can post in.
bool webhookPostable(AccordChannel channel) =>
    channel.type == 'text' || channel.type == 'announcement';

/// The text/announcement channels of a space a webhook can post in, in the
/// order given.
List<AccordChannel> webhookChannels(Iterable<AccordChannel> channels) => [
  for (final channel in channels)
    if (webhookPostable(channel)) channel,
];

/// Opens the webhook management view for [spaceId] (or a single [channelId]).
/// Gated on `manage_webhooks` at the call site.
///
/// On desktop/wide layouts this opens a constrained modal dialog; on mobile
/// portrait viewports it pushes a full-screen page so cards and masked URL
/// controls have full horizontal room.
Future<void> showAccordWebhooks(
  BuildContext context, {
  required String spaceId,
  String? channelId,
}) {
  if (shouldUseDesktopLayout(context)) {
    return showDialog<void>(
      context: context,
      builder: (_) => AccordWebhooksDialog(
        spaceId: spaceId,
        channelId: channelId,
      ),
    );
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => AccordWebhooksDialog(
        spaceId: spaceId,
        channelId: channelId,
        fullScreen: true,
      ),
    ),
  );
}

class AccordWebhooksDialog extends ConsumerStatefulWidget {
  const AccordWebhooksDialog({
    super.key,
    required this.spaceId,
    this.channelId,
    this.fullScreen = false,
  });

  final String spaceId;

  /// Optional channel scope; when null, lists and manages all webhooks in
  /// [spaceId].
  final String? channelId;

  /// When true, renders as a full-screen [Scaffold] route (mobile layout)
  /// instead of a centered [Dialog] (desktop layout).
  final bool fullScreen;

  @override
  ConsumerState<AccordWebhooksDialog> createState() =>
      _AccordWebhooksDialogState();
}

class _AccordWebhooksDialogState extends ConsumerState<AccordWebhooksDialog> {
  List<AccordWebhook>? _webhooks;
  bool _busy = false;
  String? _error;

  /// Webhook IDs whose secret execute URL the user has explicitly confirmed
  /// revealing during this view's lifetime. Empty by default so secrets are
  /// always masked until requested.
  final Set<String> _revealedIds = <String>{};

  AccordClient? get _client => ref.accordClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = _client;
    if (client == null) return;
    final channelId = widget.channelId;
    final result = channelId != null
        ? await client.webhooks.listForChannel(channelId)
        : await client.webhooks.listForSpace(widget.spaceId);
    if (!mounted || !identical(ref.accordClient, client)) return;
    setState(() {
      if (result.ok) {
        final data = result.data;
        final loaded = data is List
            ? data.whereType<AccordWebhook>().toList()
            : const <AccordWebhook>[];
        _webhooks = loaded;
        final liveIds = loaded.map((w) => w.id).toSet();
        _revealedIds.retainAll(liveIds);
        _error = null;
      } else {
        _webhooks ??= const [];
        _error = result.errorMessageOr('Could not load webhooks');
      }
    });
  }

  /// Runs a webhook mutation and reloads the list on success.
  Future<void> _run(
    Future<RestResult> Function(AccordClient) action,
    String failure, {
    String? successMessage,
  }) async {
    final client = _client;
    if (client == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await action(client);
    if (!mounted || !identical(ref.accordClient, client)) return;
    setState(() {
      _busy = false;
      if (!result.ok) _error = result.errorMessageOr(failure);
    });
    if (result.ok) {
      if (successMessage != null) showInfoSnack(context, successMessage);
      await _load();
    }
  }

  Future<void> _create(List<AccordChannel> channels) async {
    final scopedChannelId = widget.channelId;
    if (scopedChannelId == null && channels.isEmpty) return;
    final draft = await showDialog<({String name, String channelId})>(
      context: context,
      builder: (_) => _CreateWebhookDialog(
        channels: channels,
        fixedChannelId: scopedChannelId,
      ),
    );
    if (draft == null || !mounted) return;
    await _run(
      (client) => client.webhooks.create(draft.channelId, name: draft.name),
      'Could not create the webhook',
      successMessage: 'Webhook created',
    );
  }

  Future<String?> _pickChannel(
    List<AccordChannel> channels, {
    required String title,
    String? current,
  }) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (final channel in channels)
            SimpleDialogOption(
              key: ValueKey('webhook-channel-${channel.id}'),
              onPressed: () => Navigator.of(ctx).pop(channel.id),
              child: Row(
                children: [
                  Icon(
                    channel.type == 'announcement' ? Icons.campaign : Icons.tag,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      channel.name ?? channel.id,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (channel.id == current) const Icon(Icons.check, size: 16),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _rename(AccordWebhook webhook) async {
    final name = (await showTextPromptDialog(
      context,
      title: 'Rename webhook',
      label: 'Name',
      initial: webhook.name,
    ))?.trim();
    if (name == null || name.isEmpty || name == webhook.name || !mounted) {
      return;
    }
    if (name.length > maxWebhookNameLength) {
      setState(
        () => _error =
            'Webhook name must be at most $maxWebhookNameLength characters',
      );
      return;
    }
    await _run(
      (client) => client.webhooks.update(webhook.id, name: name),
      'Could not rename the webhook',
    );
  }

  Future<void> _move(
    AccordWebhook webhook,
    List<AccordChannel> channels,
  ) async {
    final channelId = await _pickChannel(
      channels,
      title: 'Post in…',
      current: webhook.channelId,
    );
    if (channelId == null || channelId == webhook.channelId || !mounted) return;
    await _run(
      (client) => client.webhooks.update(webhook.id, channelId: channelId),
      'Could not move the webhook',
    );
  }

  Future<void> _changeAvatar(AccordWebhook webhook) async {
    final cropped = await pickAndCropImage(
      context,
      aspectRatio: 1,
      circular: true,
      title: 'Crop webhook avatar',
      maxOutputDimension: 512,
    );
    if (cropped == null || !mounted) return;
    await _run(
      (client) => client.webhooks.update(
        webhook.id,
        avatar: AccordCDN.buildDataUri(cropped, 'avatar.png'),
      ),
      'Could not change the avatar',
    );
  }

  Future<void> _removeAvatar(AccordWebhook webhook) async {
    await _run(
      (client) => client.webhooks.update(webhook.id, avatar: ''),
      'Could not remove the avatar',
    );
  }

  Future<void> _toggleReveal(AccordWebhook webhook, String channelName) async {
    if (_revealedIds.contains(webhook.id)) {
      setState(() => _revealedIds.remove(webhook.id));
      return;
    }
    final ok = await showConfirmDialog(
      context,
      title: 'Reveal webhook URL?',
      message:
          'Anyone who can see your screen can use this URL to post in '
          '#$channelName.',
      confirmLabel: 'Reveal',
    );
    if (ok != true || !mounted) return;
    setState(() => _revealedIds.add(webhook.id));
    showInfoSnack(context, 'Webhook URL revealed — keep it secret');
  }

  Future<void> _copyUrl(AccordWebhook webhook, String channelName) async {
    final client = _client;
    final url = client == null ? null : webhook.executeUrl(client.rest.baseUrl);
    if (url == null) return;
    if (!_revealedIds.contains(webhook.id)) {
      final ok = await showConfirmDialog(
        context,
        title: 'Copy secret webhook URL?',
        message:
            'Anyone with this URL can post in #$channelName. '
            'Only paste it into services you trust.',
        confirmLabel: 'Copy URL',
      );
      if (ok != true || !mounted) return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    showInfoSnack(context, 'Webhook URL copied — keep it secret');
  }

  Future<void> _delete(AccordWebhook webhook) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${webhook.name}?',
      message:
          'Anything posting to its URL will stop working. '
          'Messages it already posted stay.',
      confirmLabel: 'Delete',
      danger: true,
    );
    if (ok != true || !mounted) return;
    await _run(
      (client) => client.webhooks.delete(webhook.id),
      'Could not delete the webhook',
      successMessage: 'Webhook deleted',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final cdnUrl = ref.watchCdnUrl();
    final apiBaseUrl = ref.watch(
      accordAuthProvider.select(
        (s) => s is AccordAuthLoggedIn ? s.client.rest.baseUrl : null,
      ),
    );
    final serverKey = ref.watchActiveServerKey() ?? '';
    final channels = webhookChannels(
      ref.watch(accordChannelsControllerProvider(serverKey, widget.spaceId)) ??
          const [],
    );
    String channelName(String id) =>
        channels.where((c) => c.id == id).firstOrNull?.name ??
        'unknown channel';
    final webhooks = _webhooks;
    final canCreate =
        !_busy && (widget.channelId != null || channels.isNotEmpty);

    final content = Column(
      mainAxisSize: widget.fullScreen ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.fullScreen) ...[
          const DialogTitleBar('Webhooks', icon: Icons.webhook),
          const SizedBox(height: 8),
        ],
        Text(
          'Services post into a channel through a webhook\'s secret URL — '
          'monitoring alerts, download notifications, CI results. '
          'Keep webhook URLs secret: anyone with the URL can post.',
          style: theme.textTheme.bodySmall!.copyWith(color: colors.gray),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('webhook-create'),
          onPressed: canCreate ? () => _create(channels) : null,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('New webhook'),
        ),
        if (widget.channelId == null && channels.isEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Create a text or announcement channel first to add a webhook.',
            style: theme.textTheme.labelSmall!.copyWith(color: colors.gray),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          InlineError(_error!, centered: false),
        ],
        const SizedBox(height: 12),
        Flexible(
          child: webhooks == null
              ? const LoadingView()
              : webhooks.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      'No webhooks yet.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: !widget.fullScreen,
                  itemCount: webhooks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final webhook = webhooks[index];
                    final chName = channelName(webhook.channelId);
                    final isRevealed = _revealedIds.contains(webhook.id);
                    final hasAvatar =
                        webhook.avatar != null && webhook.avatar!.isNotEmpty;
                    final avatarUrl = accordAvatarUrl(
                      AccordUser(
                        id: webhook.userId,
                        username: webhook.name,
                        avatar: webhook.avatar,
                      ),
                      cdnUrl,
                    );
                    return _WebhookCard(
                      key: ValueKey('webhook-${webhook.id}'),
                      webhook: webhook,
                      channelName: chName,
                      avatarUrl: avatarUrl,
                      apiBaseUrl: apiBaseUrl,
                      revealed: isRevealed,
                      busy: _busy,
                      canMove: widget.channelId == null && channels.length > 1,
                      hasAvatar: hasAvatar,
                      onChangeAvatar: () => _changeAvatar(webhook),
                      onRemoveAvatar: () => _removeAvatar(webhook),
                      onToggleReveal: () => _toggleReveal(webhook, chName),
                      onCopyUrl: () => _copyUrl(webhook, chName),
                      onRename: () => _rename(webhook),
                      onMove: () => _move(webhook, channels),
                      onDelete: () => _delete(webhook),
                    );
                  },
                ),
        ),
      ],
    );

    if (widget.fullScreen) {
      return Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          backgroundColor: colors.foreground,
          title: const Text('Webhooks'),
        ),
        body: SafeArea(
          child: Padding(padding: const EdgeInsets.all(16), child: content),
        ),
      );
    }

    return Dialog(
      backgroundColor: colors.foreground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: dialogConstraints(context, maxWidth: 560, maxHeight: 680),
        child: Padding(padding: const EdgeInsets.all(20), child: content),
      ),
    );
  }
}

class _WebhookCard extends StatelessWidget {
  const _WebhookCard({
    super.key,
    required this.webhook,
    required this.channelName,
    required this.avatarUrl,
    required this.apiBaseUrl,
    required this.revealed,
    required this.busy,
    required this.canMove,
    required this.hasAvatar,
    required this.onChangeAvatar,
    required this.onRemoveAvatar,
    required this.onToggleReveal,
    required this.onCopyUrl,
    required this.onRename,
    required this.onMove,
    required this.onDelete,
  });

  final AccordWebhook webhook;
  final String channelName;
  final String? avatarUrl;
  final String? apiBaseUrl;
  final bool revealed;
  final bool busy;
  final bool canMove;
  final bool hasAvatar;
  final VoidCallback onChangeAvatar;
  final VoidCallback onRemoveAvatar;
  final VoidCallback onToggleReveal;
  final VoidCallback onCopyUrl;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final baseUrl = apiBaseUrl;
    final showUrlRow = webhook.hasToken && baseUrl != null;
    final displayUrl = showUrlRow
        ? (revealed
              ? webhook.executeUrl(baseUrl)!
              : webhook.maskedExecuteUrl(baseUrl))
        : null;
    final urlStyle = theme.textTheme.labelSmall!.copyWith(
      fontFamily: 'monospace',
      color: revealed ? colors.dirtyWhite : colors.gray,
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.darkGray),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkWell(
                customBorder: const CircleBorder(),
                onTap: busy ? null : onChangeAvatar,
                child: Tooltip(
                  message: 'Change avatar',
                  child: AccordMemberAvatar(
                    avatarUrl: avatarUrl,
                    initial: accordInitial(webhook.name),
                    backgroundColor: accordIdColor(webhook.userId),
                    radius: 18,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      webhook.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '#$channelName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall!.copyWith(
                        color: colors.gray,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                key: ValueKey('webhook-menu-${webhook.id}'),
                enabled: !busy,
                tooltip: 'More',
                onSelected: (action) => switch (action) {
                  'rename' => onRename(),
                  'move' => onMove(),
                  'avatar' => onChangeAvatar(),
                  'remove_avatar' => onRemoveAvatar(),
                  _ => onDelete(),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  if (canMove)
                    const PopupMenuItem(
                      value: 'move',
                      child: Text('Change channel'),
                    ),
                  const PopupMenuItem(
                    value: 'avatar',
                    child: Text('Change avatar'),
                  ),
                  if (hasAvatar)
                    const PopupMenuItem(
                      value: 'remove_avatar',
                      child: Text('Remove avatar'),
                    ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete', style: TextStyle(color: colors.red)),
                  ),
                ],
              ),
            ],
          ),
          if (displayUrl != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              decoration: BoxDecoration(
                color: colors.darkGray,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: revealed
                        ? SelectableText(
                            displayUrl,
                            key: ValueKey('webhook-url-${webhook.id}'),
                            style: urlStyle,
                          )
                        : Text(
                            displayUrl,
                            key: ValueKey('webhook-url-${webhook.id}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: urlStyle,
                          ),
                  ),
                  IconButton(
                    key: ValueKey('webhook-reveal-${webhook.id}'),
                    tooltip: revealed
                        ? 'Hide webhook URL'
                        : 'Reveal webhook URL',
                    visualDensity: VisualDensity.compact,
                    onPressed: busy ? null : onToggleReveal,
                    icon: Icon(
                      revealed
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                      color: colors.dirtyWhite,
                    ),
                  ),
                  IconButton(
                    key: ValueKey('webhook-copy-${webhook.id}'),
                    tooltip: 'Copy webhook URL',
                    visualDensity: VisualDensity.compact,
                    onPressed: busy ? null : onCopyUrl,
                    icon: Icon(
                      Icons.copy_outlined,
                      size: 18,
                      color: colors.dirtyWhite,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CreateWebhookDialog extends StatefulWidget {
  const _CreateWebhookDialog({
    required this.channels,
    required this.fixedChannelId,
  });

  final List<AccordChannel> channels;
  final String? fixedChannelId;

  @override
  State<_CreateWebhookDialog> createState() => _CreateWebhookDialogState();
}

class _CreateWebhookDialogState extends State<_CreateWebhookDialog> {
  final TextEditingController _name = TextEditingController(text: 'Webhook');
  late String _channelId;

  @override
  void initState() {
    super.initState();
    _channelId = widget.fixedChannelId ?? widget.channels.first.id;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _name.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop((name: trimmed, channelId: _channelId));
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _name.text.trim().isNotEmpty;
    final dialogWidth = (MediaQuery.sizeOf(context).width - 96).clamp(
      220.0,
      360.0,
    );
    return AlertDialog(
      title: const Text('New webhook'),
      content: SizedBox(
        width: dialogWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('webhook-name-field'),
              controller: _name,
              autofocus: true,
              maxLength: maxWebhookNameLength,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Name',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.fixedChannelId == null) ...[
              const SizedBox(height: 12),
              Text('Channel', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final channel in widget.channels)
                        ListTile(
                          key: ValueKey('webhook-channel-${channel.id}'),
                          dense: true,
                          selected: channel.id == _channelId,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                          leading: Icon(
                            channel.type == 'announcement'
                                ? Icons.campaign
                                : Icons.tag,
                            size: 16,
                          ),
                          title: Text(
                            channel.name ?? channel.id,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: channel.id == _channelId
                              ? const Icon(Icons.check, size: 16)
                              : null,
                          onTap: () => setState(() => _channelId = channel.id),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('webhook-create-submit'),
          onPressed: canSubmit ? _submit : null,
          child: const Text('Create'),
        ),
      ],
    );
  }
}
