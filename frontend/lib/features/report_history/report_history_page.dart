import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/api_response_parser.dart';
import 'report_history_models.dart';

typedef OpenCompletedReport =
    Future<void> Function(CompletedVisitReport report);
typedef ReportReadStateChanged = void Function(ReportReadStateChange change);
typedef ReportDateRangePicker =
    Future<DateTimeRange?> Function(
      BuildContext context,
      DateTimeRange? initialRange,
    );

Color? reportUnreadRowColor(BuildContext context, bool isRead) => isRead
    ? null
    : Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35);

class LatestReportsCard extends StatefulWidget {
  const LatestReportsCard({
    super.key,
    required this.title,
    required this.reports,
    required this.target,
    required this.onOpenReport,
    required this.onViewAll,
    this.client,
    this.onReportsChanged,
    this.onReportReadStateChanged,
  });

  final String title;
  final Future<List<CompletedVisitReport>> reports;
  final ReportHistoryTarget target;
  final OpenCompletedReport onOpenReport;
  final VoidCallback onViewAll;
  final ApiClient? client;
  final VoidCallback? onReportsChanged;
  final ReportReadStateChanged? onReportReadStateChanged;

  @override
  State<LatestReportsCard> createState() => _LatestReportsCardState();
}

class _LatestReportsCardState extends State<LatestReportsCard> {
  late Future<List<CompletedVisitReport>> _reportsFuture;
  List<CompletedVisitReport>? _loadedReports;
  ReportReadFilter _readFilter = ReportReadFilter.all;
  int? _serverUnreadCount;
  bool _canMarkAllAsRead = false;
  bool _markingAllAsRead = false;
  final Set<int> _pendingReadStateIds = <int>{};

  @override
  void initState() {
    super.initState();
    _reportsFuture = widget.reports;
    _loadReadSummary();
  }

  @override
  void didUpdateWidget(covariant LatestReportsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.reports, widget.reports)) {
      _reportsFuture = widget.reports;
      _loadedReports = null;
      _loadReadSummary();
    }
  }

  String get _targetQuery => widget.target.isDoctor
      ? 'doctor_id=${widget.target.doctorId}'
      : 'pharmacy_id=${widget.target.pharmacyId}';

  Future<void> _loadReadSummary() async {
    final client = widget.client;
    if (client == null) return;
    try {
      final response = await client.get(
        '/reports/?$_targetQuery&page=1&page_size=1',
      );
      if (response.statusCode != 200) return;
      final decoded = asApiMap(decodeApiJson(response.body));
      final count = apiInt(decoded['viewer_unread_count']);
      if (!mounted) return;
      setState(() {
        _serverUnreadCount = count;
        // Bulk permission is established only by the preview endpoint.
      });
    } catch (_) {
      // The card can still render the reports it already loaded.
    }
    try {
      final response = await client.get(
        '/reports/bulk-state/preview/?$_targetQuery',
      );
      if (!mounted) return;
      setState(() => _canMarkAllAsRead = response.statusCode == 200);
      if (response.statusCode == 200) {
        final decoded = asApiMap(decodeApiJson(response.body));
        final count = apiInt(decoded['unread_count']);
        if (count != null && mounted)
          setState(() => _serverUnreadCount = count);
      }
    } catch (_) {
      // A non-manager can see report state but cannot bulk-edit it.
    }
  }

  Future<void> _refreshAfterOpen() async {
    final client = widget.client;
    if (client == null) return;
    try {
      final response = await client.get('/reports/?$_targetQuery');
      if (response.statusCode != 200) return;
      final refreshed = parseCompletedReportsBody(response.body);
      if (!mounted) return;
      setState(() => _loadedReports = refreshed);
      await _loadReadSummary();
      widget.onReportsChanged?.call();
    } catch (_) {
      // Opening a report must not fail just because a best-effort refresh did.
    }
  }

  Future<void> _markAllAsRead() async {
    final client = widget.client;
    if (client == null || _markingAllAsRead) return;
    setState(() => _markingAllAsRead = true);
    try {
      final previewResponse = await client.get(
        '/reports/bulk-state/preview/?$_targetQuery',
      );
      if (previewResponse.statusCode != 200) throw Exception();
      final preview = asApiMap(decodeApiJson(previewResponse.body));
      final unreadCount = apiInt(preview['unread_count']) ?? 0;
      if (!mounted) return;
      // Do not leave an animated progress indicator behind the modal dialog;
      // the confirmation itself is the user-visible pause in this flow.
      setState(() => _markingAllAsRead = false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Mark all reports as read?'),
          content: Text(
            'This will mark $unreadCount unread report${unreadCount == 1 ? '' : 's'} as read for this ${widget.target.isDoctor ? 'doctor' : 'pharmacy'}, including reports not currently loaded.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Mark all as read'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _markingAllAsRead = true);
      final response = await client.post(
        '/reports/bulk-state/?$_targetQuery',
        body: {'scope': 'matching', 'is_read': true},
      );
      if (response.statusCode != 200) throw Exception();
      final result = asApiMap(decodeApiJson(response.body));
      final updatedIds = (result['updated_ids'] as List? ?? const [])
          .map(apiInt)
          .whereType<int>()
          .toSet();
      if (!mounted) return;
      setState(() {
        _loadedReports = (_loadedReports ?? const [])
            .map(
              (report) => updatedIds.contains(report.id)
                  ? report.copyWith(isRead: true)
                  : report,
            )
            .toList();
        _serverUnreadCount = 0;
      });
      for (final id in updatedIds) {
        widget.onReportReadStateChanged?.call(
          ReportReadStateChange(reportId: id, isRead: true),
        );
      }
      widget.onReportsChanged?.call();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not mark reports as read.')),
        );
      }
    } finally {
      if (mounted) setState(() => _markingAllAsRead = false);
    }
  }

  Future<void> _toggleReportReadState(
    CompletedVisitReport report,
    bool nextIsRead,
  ) async {
    final client = widget.client;
    final id = report.id;
    if (client == null || id == null || _pendingReadStateIds.contains(id)) {
      return;
    }
    setState(() => _pendingReadStateIds.add(id));
    try {
      final response = await client.patch(
        '/reports/$id/state/',
        body: {'is_read': nextIsRead},
      );
      if (response.statusCode != 200) throw Exception();
      final result = asApiMap(decodeApiJson(response.body));
      final confirmedIsRead = result['is_read'] is bool
          ? result['is_read'] as bool
          : nextIsRead;
      if (!mounted) return;
      setState(() {
        final currentReports = _loadedReports ?? const <CompletedVisitReport>[];
        CompletedVisitReport? current;
        for (final item in currentReports) {
          if (item.id == id) {
            current = item;
            break;
          }
        }
        final oldIsRead = current?.isRead ?? report.isRead;
        _loadedReports = currentReports
            .map(
              (item) => item.id == id
                  ? item.copyWith(isRead: confirmedIsRead)
                  : item,
            )
            .toList();
        if (oldIsRead != confirmedIsRead) {
          final currentUnreadCount = _serverUnreadCount ??
              currentReports.where((item) => !item.isRead).length;
          _serverUnreadCount = (currentUnreadCount +
                  (confirmedIsRead ? -1 : 1))
              .clamp(0, 1 << 30);
        }
      });
      widget.onReportReadStateChanged?.call(
        ReportReadStateChange(reportId: id, isRead: confirmedIsRead),
      );
      widget.onReportsChanged?.call();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update report state.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pendingReadStateIds.remove(id));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<CompletedVisitReport>>(
            future: _reportsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Text(
                  'Could not load reports.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                );
              }
              _loadedReports ??= List<CompletedVisitReport>.of(
                snapshot.data ?? const [],
              );
              final completed = List<CompletedVisitReport>.of(_loadedReports!);
              sortCompletedReports(completed);
              final visible = filterCompletedReportsByReadState(
                completed,
                _readFilter,
              );
              final unreadCount =
                  _serverUnreadCount ??
                  completed.where((report) => !report.isRead).length;
              final reportCount = visible.length;
              if (completed.isEmpty) {
                return const Text('No completed reports yet.');
              }
              final latest = visible.take(3).toList();
              return Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '$unreadCount unread report${unreadCount == 1 ? '' : 's'}',
                      key: Key(
                        widget.target.isDoctor
                            ? 'doctor-reports-unread-count'
                            : 'pharmacy-reports-unread-count',
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<ReportReadFilter>(
                      segments: const [
                        ButtonSegment(
                          value: ReportReadFilter.all,
                          label: Text('All'),
                        ),
                        ButtonSegment(
                          value: ReportReadFilter.unread,
                          label: Text('Unread'),
                        ),
                        ButtonSegment(
                          value: ReportReadFilter.read,
                          label: Text('Read'),
                        ),
                      ],
                      selected: {_readFilter},
                      onSelectionChanged: (selection) {
                        setState(() => _readFilter = selection.first);
                      },
                    ),
                  ),
                  if (_canMarkAllAsRead) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _markingAllAsRead || unreadCount == 0
                            ? null
                            : _markAllAsRead,
                        icon: _markingAllAsRead
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.done_all),
                        label: const Text('Mark all as read'),
                      ),
                    ),
                  ],
                  if (latest.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text('No reports in this filter.'),
                      ),
                    ),
                  for (final report in latest)
                    ReportHistoryListTile(
                      report: report,
                      highlightUnread: true,
                      readStatePending: report.id != null &&
                          _pendingReadStateIds.contains(report.id),
                      onReadStateChanged: widget.client == null
                          ? null
                          : (nextIsRead) =>
                                _toggleReportReadState(report, nextIsRead),
                      onTap: () async {
                        await widget.onOpenReport(report);
                        await _refreshAfterOpen();
                      },
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key(
                        widget.target.isDoctor
                            ? 'view-all-doctor-reports'
                            : 'view-all-pharmacy-reports',
                      ),
                      onPressed: widget.onViewAll,
                      icon: const Icon(Icons.history),
                      label: Text('View all reports ($reportCount)'),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

class ReportHistoryPage extends StatefulWidget {
  ReportHistoryPage({
    super.key,
    required this.target,
    required this.onOpenReport,
    ApiClient? client,
    DateTime Function()? now,
    ReportDateRangePicker? dateRangePicker,
    this.onReportReadStateChanged,
  }) : client = client ?? apiClient,
       now = now ?? DateTime.now,
       dateRangePicker = dateRangePicker ?? _showDateRange;

  final ReportHistoryTarget target;
  final OpenCompletedReport onOpenReport;
  final ApiClient client;
  final DateTime Function() now;
  final ReportDateRangePicker dateRangePicker;
  final ReportReadStateChanged? onReportReadStateChanged;

  @override
  State<ReportHistoryPage> createState() => _ReportHistoryPageState();
}

class _ReportHistoryPageState extends State<ReportHistoryPage> {
  List<CompletedVisitReport>? _reports;
  String? _error;
  bool _loading = true;
  ReportHistoryFilter _filter = ReportHistoryFilter.all;
  ReportReadFilter _readFilter = ReportReadFilter.all;
  DateTimeRange? _customRange;
  final Set<int> _pendingReadStateIds = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await widget.client.get(widget.target.reportsPath);
      if (response.statusCode != 200) throw const _ReportLoadException();
      final reports = parseCompletedReportsBody(response.body);
      if (!mounted) return;
      setState(() {
        _reports = reports;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load report history.';
      });
    }
  }

  Future<void> _selectFilter(ReportHistoryFilter filter) async {
    if (filter != ReportHistoryFilter.custom) {
      setState(() => _filter = filter);
      return;
    }
    final range = await widget.dateRangePicker(context, _customRange);
    if (range == null || !mounted) return;
    setState(() {
      _customRange = range;
      _filter = ReportHistoryFilter.custom;
    });
  }

  Future<void> _toggleReportReadState(
    CompletedVisitReport report,
    bool nextIsRead,
  ) async {
    final id = report.id;
    if (id == null || _pendingReadStateIds.contains(id)) return;
    setState(() => _pendingReadStateIds.add(id));
    try {
      final response = await widget.client.patch(
        '/reports/$id/state/',
        body: {'is_read': nextIsRead},
      );
      if (response.statusCode != 200) throw Exception();
      final result = asApiMap(decodeApiJson(response.body));
      final confirmedIsRead = result['is_read'] is bool
          ? result['is_read'] as bool
          : nextIsRead;
      if (!mounted) return;
      setState(() {
        _reports = (_reports ?? const [])
            .map(
              (item) => item.id == id
                  ? item.copyWith(isRead: confirmedIsRead)
                  : item,
            )
            .toList();
      });
      widget.onReportReadStateChanged?.call(
        ReportReadStateChange(reportId: id, isRead: confirmedIsRead),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update report state.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pendingReadStateIds.remove(id));
      }
    }
  }

  List<CompletedVisitReport> get _filtered {
    final range = _customRange;
    final byDate = filterCompletedReports(
      _reports ?? const [],
      _filter,
      now: widget.now(),
      customRange: range == null
          ? null
          : DateTimeRangeValue(start: range.start, end: range.end),
    );
    return filterCompletedReportsByReadState(byDate, _readFilter);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Reports - ${widget.target.customerName}')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: Row(
                    children: ReportHistoryFilter.values
                        .map(
                          (filter) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(_filterLabel(filter)),
                              selected: _filter == filter,
                              onSelected: (_) => _selectFilter(filter),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: SegmentedButton<ReportReadFilter>(
                    segments: const [
                      ButtonSegment(
                        value: ReportReadFilter.all,
                        label: Text('All'),
                      ),
                      ButtonSegment(
                        value: ReportReadFilter.unread,
                        label: Text('Unread'),
                      ),
                      ButtonSegment(
                        value: ReportReadFilter.read,
                        label: Text('Read'),
                      ),
                    ],
                    selected: {_readFilter},
                    onSelectionChanged: (selection) =>
                        setState(() => _readFilter = selection.first),
                  ),
                ),
                if (_customRange != null &&
                    _filter == ReportHistoryFilter.custom)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${reportDateText(_customRange!.start)} – '
                        '${reportDateText(_customRange!.end)}',
                      ),
                    ),
                  ),
                Expanded(child: _buildList()),
              ],
            ),
    );
  }

  Widget _buildList() {
    final filtered = _filtered;
    if (filtered.isEmpty) {
      return Center(
        child: Text(
          (_reports ?? const []).isEmpty
              ? 'No completed reports yet.'
              : 'No reports in this date range.',
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        key: const Key('report-history-list'),
        padding: const EdgeInsets.all(12),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final report = filtered[index];
          return Card(
            key: Key('report-history-card-${report.id}'),
            color: reportUnreadRowColor(context, report.isRead),
            child: ReportHistoryListTile(
              report: report,
              readStatePending: report.id != null &&
                  _pendingReadStateIds.contains(report.id),
              onReadStateChanged: (nextIsRead) =>
                  _toggleReportReadState(report, nextIsRead),
              onTap: () async {
                await widget.onOpenReport(report);
                if (mounted) await _load();
              },
            ),
          );
        },
      ),
    );
  }
}

class ReportHistoryListTile extends StatelessWidget {
  const ReportHistoryListTile({
    super.key,
    required this.report,
    required this.onTap,
    this.customerLabel,
    this.highlightUnread = false,
    this.readStatePending = false,
    this.onReadStateChanged,
  });

  final CompletedVisitReport report;
  final VoidCallback onTap;
  final String? customerLabel;
  final bool highlightUnread;
  final bool readStatePending;
  final ValueChanged<bool>? onReadStateChanged;

  @override
  Widget build(BuildContext context) {
    final row = onReadStateChanged == null
        ? _buildStaticRow(context)
        : _buildInteractiveCardRow(context);
    if (!highlightUnread) return row;
    return Material(
      key: Key('report-row-${report.id}'),
      color:
          reportUnreadRowColor(context, report.isRead) ??
          Theme.of(context).colorScheme.surface,
      child: row,
    );
  }

  Widget _buildStaticRow(BuildContext context) => ListTile(
    title: Text(customerLabel ?? reportDateText(report.visitDate)),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (customerLabel != null) Text(reportDateText(report.visitDate)),
          _HistoryReportPreview(text: report.text),
        ],
      ),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Chip(
          key: Key('report-read-state-${report.id}'),
          label: Text(report.isRead ? 'Read' : 'Unread'),
          visualDensity: VisualDensity.compact,
        ),
        const SizedBox(width: 4),
        const Icon(Icons.open_in_new),
      ],
    ),
    onTap: onTap,
  );

  Widget _buildInteractiveCardRow(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  customerLabel ?? reportDateText(report.visitDate),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                if (customerLabel != null)
                  Text(reportDateText(report.visitDate)),
                _HistoryReportPreview(text: report.text),
              ],
            ),
          ),
        ),
      ),
      ActionChip(
        key: Key('report-read-state-${report.id}'),
        label: Text(report.isRead ? 'Read' : 'Unread'),
        visualDensity: VisualDensity.compact,
        onPressed: readStatePending
            ? null
            : () => onReadStateChanged!(!report.isRead),
      ),
      const SizedBox(width: 4),
      InkWell(
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.fromLTRB(4, 12, 16, 12),
          child: Icon(Icons.open_in_new),
        ),
      ),
    ],
  );
}

class _HistoryReportPreview extends StatelessWidget {
  const _HistoryReportPreview({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          maxLines: 2,
        )..layout(maxWidth: constraints.maxWidth);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (painter.didExceedMaxLines)
              Text(
                'Read more…',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        );
      },
    );
  }
}

Future<DateTimeRange?> _showDateRange(
  BuildContext context,
  DateTimeRange? initialRange,
) => showDateRangePicker(
  context: context,
  firstDate: DateTime(2000),
  lastDate: DateTime.now(),
  initialDateRange: initialRange,
);

String _filterLabel(ReportHistoryFilter filter) => switch (filter) {
  ReportHistoryFilter.all => 'All',
  ReportHistoryFilter.thisMonth => 'This month',
  ReportHistoryFilter.lastThreeMonths => 'Last 3 months',
  ReportHistoryFilter.thisYear => 'This year',
  ReportHistoryFilter.custom => 'Custom',
};

class _ReportLoadException implements Exception {
  const _ReportLoadException();
}

class MyReportsPage extends StatefulWidget {
  MyReportsPage({super.key, ApiClient? client, this.onOpenReport})
    : client = client ?? apiClient;

  final ApiClient client;
  final OpenCompletedReport? onOpenReport;

  @override
  State<MyReportsPage> createState() => _MyReportsPageState();
}

class _MyReportsPageState extends State<MyReportsPage> {
  late Future<List<CompletedVisitReport>> _reports;

  @override
  void initState() {
    super.initState();
    _reports = _load();
  }

  Future<List<CompletedVisitReport>> _load() async {
    final response = await widget.client.get('/reports/?view=all');
    if (response.statusCode != 200) throw const _ReportLoadException();
    return parseCompletedReportsBody(response.body);
  }

  void _retry() => setState(() => _reports = _load());

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My Reports')),
    body: FutureBuilder<List<CompletedVisitReport>>(
      future: _reports,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Could not load your reports.'),
                const SizedBox(height: 12),
                FilledButton(onPressed: _retry, child: const Text('Retry')),
              ],
            ),
          );
        }
        final reports = snapshot.data ?? const <CompletedVisitReport>[];
        if (reports.isEmpty) {
          return const Center(child: Text('No submitted reports yet.'));
        }
        return RefreshIndicator(
          onRefresh: () async => _retry(),
          child: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: reports.length,
            itemBuilder: (context, index) {
              final report = reports[index];
              final type = report.customerType == 'pharmacy'
                  ? 'Pharmacy'
                  : 'Doctor';
              return Card(
                child: ReportHistoryListTile(
                  report: report,
                  onTap: () async {
                    if (widget.onOpenReport != null) {
                      await widget.onOpenReport!(report);
                      if (mounted) _retry();
                      return;
                    }
                    await Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MyReportDetailPage(report: report),
                      ),
                    );
                  },
                  customerLabel:
                      '${report.customerName ?? 'Unknown customer'} • $type',
                ),
              );
            },
          ),
        );
      },
    ),
  );
}

class MyReportDetailPage extends StatelessWidget {
  const MyReportDetailPage({super.key, required this.report});

  final CompletedVisitReport report;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Report Details')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            report.customerName ?? 'Unknown customer',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            '${report.customerType == 'pharmacy' ? 'Pharmacy' : 'Doctor'} • ${reportDateText(report.visitDate)}',
          ),
          const Divider(height: 32),
          Text(report.text, style: const TextStyle(fontSize: 16)),
        ],
      ),
    ),
  );
}
