import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/messaging/utils/message_display.dart';
import 'package:bonfire/features/spaces/utils/message_time.dart';
import 'package:bonfire/features/spaces/utils/search_query.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/responsive_dialog.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The channel and message selected from a search result.
class AccordSearchSelection {
  const AccordSearchSelection({
    required this.channelId,
    required this.messageId,
  });
  final String channelId;
  final String messageId;
}

Future<AccordSearchSelection?> showAccordSearch(
  BuildContext context, {
  required String spaceId,
}) {
  return showDialog<AccordSearchSelection>(
    context: context,
    builder: (_) => _SearchDialog(spaceId: spaceId),
  );
}

class _SearchDialog extends ConsumerStatefulWidget {
  const _SearchDialog({required this.spaceId});

  final String spaceId;

  @override
  ConsumerState<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends ConsumerState<_SearchDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode();
  Timer? _debounce;
  int _requestId = 0;

  List<AccordMessage>? _messages;
  List<AccordMember>? _members;
  bool _loading = false;

  static const _quickFilters = [
    (label: 'from:', insert: 'from:@'),
    (label: 'in:', insert: 'in:#'),
    (label: 'before:', insert: 'before:'),
    (label: 'after:', insert: 'after:'),
    (label: 'pinned:true', insert: 'pinned:true'),
  ];

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs.dispose();
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  AccordClient? get _client => ref.accordClient;

  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _requestId++;
      setState(() {
        _messages = null;
        _members = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(trimmed));
  }

  void _insertFilter(String token) {
    final current = _query.text;
    final needsSpace = current.isNotEmpty && !RegExp(r'\s$').hasMatch(current);
    final next = '$current${needsSpace ? ' ' : ''}$token';
    _query.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _queryFocus.requestFocus();
    if (!token.endsWith(':') && !token.endsWith('@') && !token.endsWith('#')) {
      _onChanged(next);
    }
  }

  /// Turns the typed filters into the search endpoint's query parameters:
  /// `from:` resolves against the space's member cache (falling back to the
  /// user cache), `in:` resolves against the channel list, and validated dates
  /// and `pinned:` pass straight through.
  Map<String, dynamic> _filterParams(ParsedSearchQuery parsed) {
    final params = <String, dynamic>{};
    final serverKey = ref.readActiveServerKey() ?? '';
    if (parsed.from case final from?) {
      final needle = from.toLowerCase();
      final members = ref.read(
        accordMembersControllerProvider(serverKey, widget.spaceId),
      );
      final member = members?.values.firstWhereOrNull(
        (m) =>
            m.userId.toLowerCase() == needle ||
            m.user?.username.toLowerCase() == needle ||
            m.user?.displayName?.toLowerCase() == needle ||
            m.nickname?.toLowerCase() == needle ||
            accordMemberName(m).toLowerCase() == needle,
      );
      String? authorId = member?.user?.id ?? member?.userId;
      if (authorId == null || authorId.isEmpty) {
        final users = ref.read(accordUsersControllerProvider(serverKey));
        final user = users.values.firstWhereOrNull(
          (u) =>
              u.id.toLowerCase() == needle ||
              u.username.toLowerCase() == needle ||
              u.displayName?.toLowerCase() == needle ||
              accordUserName(u).toLowerCase() == needle,
        );
        authorId = user?.id;
      }
      // An unknown name must match nothing, not everything.
      params['author_id'] = (authorId != null && authorId.isNotEmpty)
          ? authorId
          : '-';
    }
    if (parsed.inChannel case final name?) {
      final channels = ref.read(
        accordChannelsControllerProvider(serverKey, widget.spaceId),
      );
      final channel = channels?.firstWhereOrNull(
        (c) => (c.name ?? '').toLowerCase() == name.toLowerCase(),
      );
      params['channel_id'] = channel?.id ?? '-';
    }
    if (parsed.before case final before?) params['before'] = before;
    if (parsed.after case final after?) params['after'] = after;
    if (parsed.pinned case final pinned?) params['pinned'] = '$pinned';
    return params;
  }

  Future<void> _run(String query) async {
    final client = _client;
    if (client == null) return;
    final requestId = ++_requestId;
    final parsed = parseSearchQuery(query);
    final memberQuery = parsed.text.isNotEmpty
        ? parsed.text
        : (parsed.from ?? query);
    final results = await Future.wait([
      client.messages.search(
        widget.spaceId,
        parsed.text,
        query: _filterParams(parsed),
      ),
      client.members.search(widget.spaceId, memberQuery),
    ]);
    if (!mounted || requestId != _requestId) return;
    final messageResult = results[0];
    final memberResult = results[1];
    final messageData = messageResult.data;
    final memberData = memberResult.data;
    setState(() {
      _messages = messageResult.ok && messageData is List
          ? messageData.whereType<AccordMessage>().toList()
          : const [];
      _members = memberResult.ok && memberData is List
          ? memberData.whereType<AccordMember>().toList()
          : const [];
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final desktop =
        shouldUseDesktopLayout(context) &&
        MediaQuery.sizeOf(context).width >= 600;
    final serverKey = ref.readActiveServerKey() ?? '';
    // Keep member and channel caches warm while search is open so from:/in:
    // filters and result metadata (#channel, author name) resolve immediately.
    ref.watch(accordMembersControllerProvider(serverKey, widget.spaceId));
    ref.watch(accordChannelsControllerProvider(serverKey, widget.spaceId));

    final resultsBody = _loading
        ? const Padding(padding: EdgeInsets.all(32), child: LoadingView())
        : TabBarView(
            controller: _tabs,
            children: [
              _buildMessages(theme, colors, desktop: desktop),
              _buildMembers(theme),
            ],
          );

    final content = Column(
      mainAxisSize: desktop ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            desktop ? 16 : 12,
            desktop ? 16 : 8,
            8,
            8,
          ),
          child: Row(
            children: [
              if (!desktop)
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back, size: 20),
                ),
              Expanded(
                child: TextField(
                  controller: _query,
                  focusNode: _queryFocus,
                  autofocus: true,
                  onChanged: _onChanged,
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: desktop
                        ? 'Search — from:@user in:#channel before:2026-01-31 pinned:true'
                        : 'Search messages and members',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              if (desktop)
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close, size: 18),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: desktop ? 16 : 12),
            itemCount: _quickFilters.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final filter = _quickFilters[index];
              return ActionChip(
                label: Text(filter.label, style: theme.textTheme.labelSmall),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () => _insertFilter(filter.insert),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Messages'),
            Tab(text: 'Members'),
          ],
        ),
        if (desktop)
          Flexible(child: resultsBody)
        else
          Expanded(child: resultsBody),
      ],
    );

    if (!desktop) {
      return Dialog.fullscreen(child: SafeArea(child: content));
    }

    return Dialog(
      child: ConstrainedBox(
        constraints: dialogConstraints(context, maxWidth: 560, maxHeight: 640),
        child: content,
      ),
    );
  }

  Widget _buildMessages(
    ThemeData theme,
    BonfireThemeExtension colors, {
    required bool desktop,
  }) {
    final messages = _messages;
    if (messages == null) {
      return _hint('Type to search messages', theme);
    }
    if (messages.isEmpty) {
      return _hint('No messages found', theme);
    }
    final serverKey = ref.readActiveServerKey() ?? '';
    final members = ref.watch(
      accordMembersControllerProvider(serverKey, widget.spaceId),
    );
    final channels = ref.watch(
      accordChannelsControllerProvider(serverKey, widget.spaceId),
    );
    final users = ref.watch(accordUsersControllerProvider(serverKey));
    final ensureUser = ref
        .read(accordUsersControllerProvider(serverKey).notifier)
        .ensure;
    final metaStyle = theme.textTheme.labelSmall?.copyWith(color: colors.gray);
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: messages.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final message = messages[index];
        final name = accordMessageAuthorName(
          message,
          member: members?[message.authorId],
          user: users[message.authorId],
          ensure: ensureUser,
        );
        final content = plainMessagePreview(
          accordMessageText(message, authorName: name),
        );
        final channelName = channels
            ?.firstWhereOrNull((c) => c.id == message.channelId)
            ?.name;
        final timestamp = messageTimestampFromIso(message.timestamp);
        final Widget title = desktop
            ? Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (timestamp.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              timestamp,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: metaStyle,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (channelName != null) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(
                        '#$channelName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: metaStyle,
                      ),
                    ),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      if (channelName != null) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 140),
                          child: Text(
                            '#$channelName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: metaStyle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (timestamp.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        timestamp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: metaStyle,
                      ),
                    ),
                ],
              );
        return ListTile(
          title: title,
          subtitle: Text(
            content.isEmpty ? '(attachment)' : content,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => Navigator.of(context).pop(
            AccordSearchSelection(
              channelId: message.channelId,
              messageId: message.id,
            ),
          ),
        );
      },
    );
  }

  Widget _buildMembers(ThemeData theme) {
    final members = _members;
    if (members == null) {
      return _hint('Type to search members', theme);
    }
    if (members.isEmpty) {
      return _hint('No members found', theme);
    }
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: members.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final member = members[index];
        return ListTile(
          leading: const Icon(Icons.person_outline, size: 20),
          title: Text(
            accordMemberName(member),
            style: theme.textTheme.titleSmall,
          ),
        );
      },
    );
  }

  Widget _hint(String text, ThemeData theme) => Padding(
    padding: const EdgeInsets.all(32),
    child: Center(child: Text(text, style: theme.textTheme.bodyMedium)),
  );
}
