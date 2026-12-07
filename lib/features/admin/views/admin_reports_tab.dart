import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/admin/views/admin_list_scaffold.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/shared/components/load_more_footer.dart';
import 'package:bonfire/shared/components/moderation_report_row.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/self_loading_list.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _reportPageSize = 25;

/// Instance-admin "Reports" tab: loads the server-wide report queue via
/// `GET /admin/reports` (including space-less DM reports and spaces the admin
/// has not joined), with `before`-cursor pagination and `PATCH /admin/reports`
/// resolution.
class AdminReportsTab extends ConsumerStatefulWidget {
  const AdminReportsTab({super.key});

  @override
  ConsumerState<AdminReportsTab> createState() => _AdminReportsTabState();
}

class _AdminReportsTabState extends ConsumerState<AdminReportsTab>
    with PaginatedListState<AccordReport, AdminReportsTab> {
  bool _busy = false;
  String? _status = 'pending';

  AccordClient? get _client => ref.accordClient;

  @override
  int get pageSize => _reportPageSize;

  @override
  bool get canLoad => _client != null;

  @override
  String? itemId(AccordReport item) => item.id.isEmpty ? null : item.id;

  @override
  Future<RestResult> fetchPage({String? before}) => _client!.reports.listAll(
    query: {
      if (_status != null) 'status': _status,
      'limit': _reportPageSize,
      if (before != null) 'before': before,
    },
  );

  @override
  List<AccordReport> parseItems(Object? data) => data is List
      ? data.whereType<AccordReport>().where((r) => r.id.isNotEmpty).toList()
      : const [];

  @override
  String loadError(RestResult result) =>
      result.errorOr('Failed to load reports');

  @override
  String loadMoreError(RestResult result) =>
      result.errorOr('Failed to load more');

  void _onAction(
    AccordReport report,
    ModerationReportAction action,
    ModerationReportResolution resolved,
  ) {
    final client = _client;
    if (client == null) return;
    runModerationReportAction(
      context,
      client,
      spaceId: report.spaceId,
      report: report,
      action: action,
      useAdminEndpoint: true,
      targetUserId: resolved.targetUserId,
      targetUserName: resolved.targetUserName,
      onBusy: (busy) => setState(() => _busy = busy),
      onError: (message) => setState(() => error = message),
      onResolved: (newStatus, actionTaken) {
        final keepInList = _status == null || _status == newStatus;
        var shouldReload = false;
        setState(() {
          if (keepInList) {
            report.status = newStatus;
            if (actionTaken != null) report.actionTaken = actionTaken;
          } else {
            items.removeWhere((e) => e.id == report.id);
            shouldReload = items.isEmpty && hasMore;
          }
        });
        if (shouldReload) load();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final spaces = ref.watch(spacesControllerProvider) ?? const <AccordSpace>[];
    final spaceNames = {
      for (final space in spaces)
        if (space.id.isNotEmpty && space.name.isNotEmpty) space.id: space.name,
    };

    return AdminListScaffold(
      error: error,
      loading: loading,
      isEmpty: items.isEmpty,
      emptyMessage: 'No reports',
      header: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                children: [
                  for (final s in moderationReportStatuses)
                    ChoiceChip(
                      label: Text(s.label),
                      selected: _status == s.value,
                      onSelected: loading
                          ? null
                          : (_) {
                              setState(() => _status = s.value);
                              load();
                            },
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh, size: 18),
            ),
          ],
        ),
      ),
      list: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: items.length + (hasMore ? 1 : 0),
        separatorBuilder: (_, _) =>
            Divider(height: 16, color: colors.background),
        itemBuilder: (context, i) {
          if (i >= items.length) {
            return LoadMoreFooter(
              loading: loadingMore,
              onPressed: loadMore,
              spinnerPadding: const EdgeInsets.all(8),
            );
          }
          final report = items[i];
          return ModerationReportRow(
            key: report.id.isNotEmpty ? ValueKey(report.id) : null,
            report: report,
            spaceName: report.spaceId.isEmpty
                ? null
                : spaceNames[report.spaceId],
            busy: _busy,
            canDeleteMessage: true,
            canKick: true,
            canBan: true,
            onAction: _onAction,
          );
        },
      ),
    );
  }
}
