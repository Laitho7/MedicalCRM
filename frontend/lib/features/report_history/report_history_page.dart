import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import 'report_history_models.dart';

typedef OpenCompletedReport =
    Future<void> Function(CompletedVisitReport report);
typedef ReportDateRangePicker =
    Future<DateTimeRange?> Function(
      BuildContext context,
      DateTimeRange? initialRange,
    );

class LatestReportsCard extends StatelessWidget {
  const LatestReportsCard({
    super.key,
    required this.title,
    required this.reports,
    required this.target,
    required this.onOpenReport,
    required this.onViewAll,
  });

  final String title;
  final Future<List<CompletedVisitReport>> reports;
  final ReportHistoryTarget target;
  final OpenCompletedReport onOpenReport;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          FutureBuilder<List<CompletedVisitReport>>(
            future: reports,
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
              final completed = List<CompletedVisitReport>.of(
                snapshot.data ?? const [],
              );
              sortCompletedReports(completed);
              if (completed.isEmpty) {
                return const Text('No completed reports yet.');
              }
              final latest = completed.take(3).toList();
              return Column(
                children: [
                  for (final report in latest)
                    ReportHistoryListTile(
                      report: report,
                      onTap: () => onOpenReport(report),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key(
                        target.isDoctor
                            ? 'view-all-doctor-reports'
                            : 'view-all-pharmacy-reports',
                      ),
                      onPressed: onViewAll,
                      icon: const Icon(Icons.history),
                      label: Text('View all reports (${completed.length})'),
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
  }) : client = client ?? apiClient,
       now = now ?? DateTime.now,
       dateRangePicker = dateRangePicker ?? _showDateRange;

  final ReportHistoryTarget target;
  final OpenCompletedReport onOpenReport;
  final ApiClient client;
  final DateTime Function() now;
  final ReportDateRangePicker dateRangePicker;

  @override
  State<ReportHistoryPage> createState() => _ReportHistoryPageState();
}

class _ReportHistoryPageState extends State<ReportHistoryPage> {
  List<CompletedVisitReport>? _reports;
  String? _error;
  bool _loading = true;
  ReportHistoryFilter _filter = ReportHistoryFilter.all;
  DateTimeRange? _customRange;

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

  List<CompletedVisitReport> get _filtered {
    final range = _customRange;
    return filterCompletedReports(
      _reports ?? const [],
      _filter,
      now: widget.now(),
      customRange: range == null
          ? null
          : DateTimeRangeValue(start: range.start, end: range.end),
    );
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
            child: ReportHistoryListTile(
              report: report,
              onTap: () async {
                await widget.onOpenReport(report);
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
  });

  final CompletedVisitReport report;
  final VoidCallback onTap;
  final String? customerLabel;

  @override
  Widget build(BuildContext context) => ListTile(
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
    trailing: const Icon(Icons.open_in_new),
    onTap: onTap,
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
