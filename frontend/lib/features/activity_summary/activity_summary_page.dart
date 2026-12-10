part of '../../main.dart';

class AdminMonthlySummaryPage extends StatefulWidget {
  const AdminMonthlySummaryPage({super.key});
  @override
  State<AdminMonthlySummaryPage> createState() =>
      _AdminMonthlySummaryPageState();
}

class _AdminMonthlySummaryPageState extends State<AdminMonthlySummaryPage>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final TabController _tabs;
  late Map<String, String> _draft;
  late Map<String, String> _requested;
  Map<String, String>? _displayed;
  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _representatives = [];
  List<String> _governorates = [];
  final Map<String, Future<http.Response>> _inFlight = {};
  String? _activeSignature;
  int _generation = 0;
  bool _loading = false;
  String? _error;
  int _tab = 0;
  bool _weekly = false;
  String _view = 'reported_in_period';
  String _days = '30';

  Map<String, String> _defaults() {
    final now = DateTime.now();
    return {
      'range': 'month',
      'year': '${now.year}',
      'month': '${now.month}',
      'customer_type': 'All',
      'classification': 'All',
      'representative': 'All',
      'governorate': 'All',
      'operational_status': 'ACTIVE',
      'start_date': _date(now),
      'end_date': _date(now),
    };
  }

  String _date(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  String _signature(Map<String, String> filters) {
    final keys = filters.keys.toList()..sort();
    return Uri(
      queryParameters: {for (final key in keys) key: filters[key]},
    ).query;
  }

  bool get _dirty => _signature(_draft) != _signature(_requested);
  Map<String, dynamic> get _metrics =>
      Map<String, dynamic>.from(_data?['metrics'] ?? {});
  Map<String, dynamic> get _coverage =>
      Map<String, dynamic>.from(_data?['coverage'] ?? {});
  int _number(Map data, String key) => _asInt(data[key]) ?? 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _draft = _defaults();
    _requested = Map.of(_draft);
    _load();
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load({Map<String, String>? filters, int page = 1}) async {
    final scope = Map<String, String>.of(filters ?? _requested);
    final query = Map<String, String>.of(scope)
      ..removeWhere((key, value) => value == 'All');
    if (query['range'] != 'month') {
      query.remove('year');
      query.remove('month');
    }
    if (query['range'] != 'custom') {
      query.remove('start_date');
      query.remove('end_date');
    }
    query.addAll({
      'coverage_view': _view,
      'not_visited_days': _days,
      'coverage_page': '$page',
      'coverage_page_size': '25',
      'include_coverage_details': _tab == 1 ? '1' : '0',
      'compact': '1',
    });
    final signature = _signature(query);
    if (_loading && _activeSignature == signature) return;
    _activeSignature = signature;
    final pending = _inFlight.putIfAbsent(
      signature,
      () => apiClient.get('/dashboard/monthly-reports/?$signature'),
    );
    final generation = ++_generation;
    setState(() {
      _requested = scope;
      _loading = true;
      _error = null;
    });
    try {
      final response = await pending;
      if (response.statusCode != 200) {
        throw const ApiResponseFormatException();
      }
      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map ||
          decoded['metrics'] is! Map ||
          decoded['coverage'] is! Map ||
          decoded['results'] is! List) {
        throw const ApiResponseFormatException();
      }
      final coverage = decoded['coverage'] as Map;
      if (_number(coverage, 'eligible') !=
          _number(coverage, 'reported_in_period') +
              _number(coverage, 'not_recorded_in_period')) {
        throw const ApiResponseFormatException();
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = Map<String, dynamic>.from(decoded);
        _displayed = scope;
        // References come from the already-authorized summary response, never
        // an extra request or a process-wide permission-sensitive cache.
        _representatives = (decoded['results'] as List)
            .map((r) => Map<String, dynamic>.from(r as Map))
            .toList();
        _governorates =
            ((decoded['filter_options']?['governorates'] ?? []) as List)
                .map((v) => v.toString())
                .toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error =
              'Could not load results. Previous results retain their original scope.';
        });
      }
    } finally {
      _inFlight.remove(signature);
    }
  }

  String _representativeLabel(Map<String, dynamic> row) {
    final name = row['representative_name'].toString();
    final duplicate =
        _representatives.where((r) => r['representative_name'] == name).length >
        1;
    return duplicate
        ? '$name (${row['representative_username'] ?? row['manager_name'] ?? 'Unassigned manager'}${row['governorate'] == null ? '' : ', ${row['governorate']}'})'
        : name;
  }

  String _label(String value) => switch (value) {
    'All' => 'All',
    'ACTIVE' => 'Active',
    'all' => 'All statuses',
    'CLOSED' => 'Closed',
    'INACTIVE_TRAVELLED' => 'Inactive – travelled',
    'AWAITING_NEW_LOCATION' => 'Awaiting new location',
    'DECEASED' => 'Deceased',
    'UNRATED' => 'Unrated',
    'doctor' => 'Doctors',
    'pharmacy' => 'Pharmacies',
    'today' => 'Today',
    'week' => 'This week',
    'month' => 'Month',
    'custom' => 'Custom dates',
    'reported_in_period' => 'Visited during the period',
    'not_recorded_in_period' => 'Not visited during the period',
    'no_recorded_for_days' => 'No recorded visit for $_days days',
    'no_recorded_reports' => 'No recorded visit history',
    _ => value,
  };

  Widget _dropdown(
    String key,
    String label,
    List<String> values, {
    Map<String, String>? labels,
  }) {
    return SummaryHelp(
      id: key,
      value: labels?[_draft[key]] ?? _label(_draft[key] ?? 'Not available'),
      child: DropdownButtonFormField<String>(
        key: ValueKey('filter-$key'),
        initialValue: values.contains(_draft[key]) ? _draft[key] : values.first,
        isExpanded: true,
        itemHeight: null,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        items: values
            .map(
              (v) => DropdownMenuItem(
                value: v,
                child: Text(labels?[v] ?? _label(v)),
              ),
            )
            .toList(),
        onChanged: (value) => setState(() => _draft[key] = value!),
      ),
    );
  }

  Widget _wrap(List<Widget> children, {double width = 250}) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = (constraints.maxWidth / width).floor().clamp(1, 4);
      final itemWidth = (constraints.maxWidth - (columns - 1) * 12) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: children
            .map((child) => SizedBox(width: itemWidth, child: child))
            .toList(),
      );
    },
  );

  Future<void> _pickDate(String key) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_draft[key]!),
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 2),
    );
    if (picked != null && mounted) {
      setState(() {
        _draft[key] = _date(picked);
        if (_draft['start_date']!.compareTo(_draft['end_date']!) > 0) {
          _draft[key == 'start_date' ? 'end_date' : 'start_date'] = _date(
            picked,
          );
        }
      });
    }
  }

  String _scope(Map<String, String> scope) {
    final rep = _representatives.where(
      (r) => '${r['representative_id']}' == scope['representative'],
    );
    return [
      scope['representative'] == 'All'
          ? 'All authorized representatives'
          : rep.isEmpty
          ? 'Selected authorized representative'
          : _representativeLabel(rep.first),
      scope['governorate'] == 'All'
          ? 'All authorized governorates'
          : scope['governorate']!,
      scope['customer_type'] == 'All'
          ? 'Doctors and pharmacies'
          : _label(scope['customer_type']!),
      scope['classification'] == 'All'
          ? 'All classifications'
          : _label(scope['classification']!),
      'Roster status: ${_label(scope['operational_status']!)}',
    ].join(' • ');
  }

  Widget _card(String label, int value, String helpId) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$value', style: Theme.of(context).textTheme.headlineSmall),
          SummaryHelp(id: helpId, value: '$value', child: Text(label)),
        ],
      ),
    ),
  );

  Widget _activity() {
    final reports =
        (_metrics[_weekly ? 'weekly_report_counts' : 'daily_report_counts'] ??
                [])
            as List;
    final visits =
        (_metrics[_weekly ? 'weekly_visit_counts' : 'daily_visit_counts'] ?? [])
            as List;
    final visitCounts = {
      for (final row in visits)
        row[_weekly ? 'week_start' : 'date']: row['count'],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final weekly in [false, true])
              SummaryHelp(
                id: weekly ? 'weekly' : 'daily',
                child: ChoiceChip(
                  label: Text(weekly ? 'Weekly' : 'Daily'),
                  selected: _weekly == weekly,
                  onSelected: (_) => setState(() => _weekly = weekly),
                ),
              ),
          ],
        ),
        const Wrap(
          children: [
            SummaryHelp(id: 'period', child: Text('Period')),
            SummaryHelp(id: 'period_reports', child: Text('Reports')),
            SummaryHelp(id: 'period_visits', child: Text('Visits')),
          ],
        ),
        for (final row in reports)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                SizedBox(
                  width: _weekly ? 280 : 180,
                  child: SummaryHelp(
                    id: 'period',
                    child: Text(
                      _weekly
                          ? '${row['week_start']} – ${row['week_end']}'
                          : '${row['date']}',
                    ),
                  ),
                ),
                SummaryHelp(
                  id: 'period_reports',
                  child: Text('${row['count']} reports'),
                ),
                SummaryHelp(
                  id: 'period_visits',
                  child: Text(
                    '${visitCounts[row[_weekly ? 'week_start' : 'date']] ?? 0} visits',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _coveragePanel() {
    final coverage = _coverage;
    final page = _number(coverage, 'page');
    final pages = _number(coverage, 'num_pages');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SummaryHelp(
          id: 'eligible',
          child: Text(
            'Eligible roster: ${_number(coverage, 'eligible')} customers',
          ),
        ),
        SummaryHelp(
          id: 'reported_in_period',
          child: Text(
            'With visits recorded: ${_number(coverage, 'reported_in_period')}',
          ),
        ),
        SummaryHelp(
          id: 'not_recorded_in_period',
          child: Text(
            'Without visits recorded: ${_number(coverage, 'not_recorded_in_period')}',
          ),
        ),
        const SummaryHelp(
          id: 'ownership_note',
          child: Text(
            'Coverage uses the current eligible roster and includes history before reassignment. Activity belongs to the historical report owner, so its customer counts can differ.',
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final view in [
              'reported_in_period',
              'not_recorded_in_period',
              'no_recorded_for_days',
              'no_recorded_reports',
            ])
              SummaryHelp(
                id: view,
                value: view == 'no_recorded_for_days'
                    ? '$_days days; reference: ${coverage['reference_date'] ?? 'Not available'}'
                    : _label(view),
                child: ChoiceChip(
                  label: Text(_label(view)),
                  selected: _view == view,
                  onSelected: _loading
                      ? null
                      : (_) {
                          setState(() => _view = view);
                          _load();
                        },
                ),
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final days in ['7', '14', '30', '60', '90', '180'])
              SummaryHelp(
                id: 'threshold',
                value:
                    '$days days; reference: ${coverage['reference_date'] ?? 'Not available'}',
                child: ChoiceChip(
                  label: Text('$days days'),
                  selected: _days == days,
                  onSelected: _loading
                      ? null
                      : (_) {
                          setState(() => _days = days);
                          _load();
                        },
                ),
              ),
          ],
        ),
        SummaryHelp(
          id: 'coverage_context',
          child: Text('Displayed view: ${_coverageViewLabel(coverage)}.'),
        ),
        SummaryHelp(
          id: 'reference_date',
          child: Text(
            'Reference date: ${coverage['reference_date'] ?? 'Not available'}',
          ),
        ),
        if (coverage['coverage_view'] == 'no_recorded_for_days')
          const SummaryHelp(
            id: 'overlap_note',
            child: Text('Includes customers with no recorded visit history.'),
          ),
        if (coverage['details_loaded'] == false)
          SummaryHelp(
            id: 'load_details',
            child: TextButton(
              onPressed: _loading ? null : () => _load(),
              child: const Text('Load customer details'),
            ),
          ),
        if (coverage['details_loaded'] != false) ...[
          SummaryHelp(
            id: 'pagination',
            child: Text(
              '${coverage['count'] ?? 0} customers • Page $page of $pages',
            ),
          ),
          if (((coverage['results'] ?? []) as List).isEmpty)
            const SummaryHelp(
              id: 'empty',
              child: Text('No customers in this view.'),
            ),
          for (final raw in (coverage['results'] ?? []) as List)
            _customer(Map<String, dynamic>.from(raw as Map)),
          Wrap(
            spacing: 12,
            children: [
              SummaryHelp(
                id: 'previous',
                child: OutlinedButton(
                  onPressed: _loading || page <= 1
                      ? null
                      : () => _load(page: page - 1),
                  child: const Text('Previous customers'),
                ),
              ),
              SummaryHelp(
                id: 'next',
                child: OutlinedButton(
                  onPressed: _loading || page >= pages
                      ? null
                      : () => _load(page: page + 1),
                  child: const Text('Next customers'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  String _coverageViewLabel(Map coverage) =>
      coverage['coverage_view'] == 'no_recorded_for_days'
      ? 'No recorded visit for ${coverage['not_visited_days']} days'
      : _label('${coverage['coverage_view']}');

  Widget _customer(Map<String, dynamic> row) {
    String field(String key) => row[key] == null || '${row[key]}'.trim().isEmpty
        ? 'Not available'
        : '${row[key]}';
    final id = _asInt(row['customer_id']);
    final validType = ['doctor', 'pharmacy'].contains(row['customer_type']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 12,
          children: [
            SummaryHelp(
              id: 'customer_name',
              child: Text(field('customer_name')),
            ),
            SummaryHelp(
              id: 'customer_type_field',
              child: Text('Type: ${_label(field('customer_type'))}'),
            ),
            SummaryHelp(
              id: 'customer_classification',
              child: Text('Classification: ${_label(field('classification'))}'),
            ),
            SummaryHelp(
              id: 'customer_rep',
              child: Text('Representative: ${field('representative_name')}'),
            ),
            SummaryHelp(id: 'area', child: Text('Area: ${field('area')}')),
            SummaryHelp(
              id: 'status',
              child: Text('Status: ${_label(field('operational_status'))}'),
            ),
            SummaryHelp(
              id: 'last_visit',
              value:
                  '${row['last_qualifying_report_date'] ?? 'No recorded history'}; reference: ${_coverage['reference_date'] ?? 'Not available'}',
              child: Text(
                'Last recorded visit: ${row['last_qualifying_report_date'] ?? 'No recorded history'}',
              ),
            ),
            SummaryHelp(
              id: 'elapsed',
              value:
                  '${field('days_since_last_report')}; reference: ${_coverage['reference_date'] ?? 'Not available'}',
              child: Text(
                'Days since recorded visit: ${field('days_since_last_report')}',
              ),
            ),
            SummaryHelp(
              id: 'open_customer',
              child: TextButton(
                onPressed: id == null || !validType
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => row['customer_type'] == 'doctor'
                              ? DoctorDetailsPage(
                                  doctorId: id,
                                  doctorName: field('customer_name'),
                                )
                              : PharmacistDetailsPage(
                                  pharmacyId: id,
                                  pharmacistName: field('customer_name'),
                                ),
                        ),
                      ),
                child: const Text('Open customer card'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final metrics = _metrics;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 80 * MediaQuery.textScalerOf(context).scale(1),
        title: const SummaryHelp(
          id: 'title',
          child: Text(
            'Activity & Coverage Summary',
            style: TextStyle(fontSize: 18),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: SingleChildScrollView(
          key: const PageStorageKey('activity-summary-scroll'),
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (Navigator.of(context).canPop())
                SummaryHelp(
                  id: 'back',
                  child: TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Back'),
                  ),
                ),
              const SummaryHelp(
                id: 'filters',
                child: Text(
                  'Date range and filters',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 12),
              _wrap([
                _dropdown('range', 'Range', [
                  'today',
                  'week',
                  'month',
                  'custom',
                ]),
                if (_draft['range'] == 'month') ...[
                  _dropdown('month', 'Month', [
                    for (var m = 1; m <= 12; m++) '$m',
                  ]),
                  _dropdown('year', 'Year', [
                    for (
                      var y = DateTime.now().year - 5;
                      y <= DateTime.now().year + 1;
                      y++
                    )
                      '$y',
                  ]),
                ],
                if (_draft['range'] == 'custom') ...[
                  SummaryHelp(
                    id: 'start_date',
                    child: OutlinedButton(
                      onPressed: () => _pickDate('start_date'),
                      child: Text('Start: ${_draft['start_date']}'),
                    ),
                  ),
                  SummaryHelp(
                    id: 'end_date',
                    child: OutlinedButton(
                      onPressed: () => _pickDate('end_date'),
                      child: Text('End: ${_draft['end_date']}'),
                    ),
                  ),
                ],
                _dropdown(
                  'representative',
                  'Representative',
                  [
                    'All',
                    ..._representatives.map((r) => '${r['representative_id']}'),
                  ],
                  labels: {
                    for (final r in _representatives)
                      '${r['representative_id']}': _representativeLabel(r),
                  },
                ),
                _dropdown('governorate', 'Governorate', [
                  'All',
                  ..._governorates,
                ]),
                _dropdown('customer_type', 'Customer type', [
                  'All',
                  'doctor',
                  'pharmacy',
                ]),
                _dropdown('classification', 'Current classification', [
                  'All',
                  'A+',
                  'A',
                  'B',
                  'C',
                  'UNRATED',
                ]),
                _dropdown('operational_status', 'Included customer status', [
                  'ACTIVE',
                  'all',
                  'CLOSED',
                  'INACTIVE_TRAVELLED',
                  'AWAITING_NEW_LOCATION',
                  'DECEASED',
                ]),
              ]),
              const SizedBox(height: 12),
              SummaryHelp(
                id: 'pending',
                child: Text(
                  _dirty
                      ? 'Selections changed — not applied to displayed results.'
                      : 'Selections match requested filters.',
                ),
              ),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  SummaryHelp(
                    id: 'apply',
                    child: FilledButton(
                      onPressed: _loading && !_dirty
                          ? null
                          : () => _load(filters: Map.of(_draft)),
                      child: const Text('Show results'),
                    ),
                  ),
                  SummaryHelp(
                    id: 'reset',
                    child: TextButton(
                      onPressed: () => setState(() => _draft = _defaults()),
                      child: const Text('Reset filters'),
                    ),
                  ),
                  SummaryHelp(
                    id: 'refresh',
                    child: OutlinedButton(
                      onPressed: _loading ? null : () => _load(),
                      child: const Text('Refresh results'),
                    ),
                  ),
                ],
              ),
              const SummaryHelp(
                id: 'filter_note',
                child: Text(
                  'Reset restores default selections; Show results applies them. Refresh updates the requested scope without applying draft edits.',
                ),
              ),
              const SizedBox(height: 12),
              if (_loading)
                const SummaryHelp(
                  id: 'loading',
                  child: LinearProgressIndicator(),
                ),
              if (_error != null)
                SummaryHelp(
                  id: 'error',
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_data != null) ...[
                SummaryHelp(
                  id: 'results',
                  child: Text(
                    _loading || _error != null
                        ? 'Previous results'
                        : 'Displayed results',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                SummaryHelp(
                  id: 'applied_dates',
                  child: Text(
                    '${metrics['start_date']} – ${metrics['end_date']}',
                  ),
                ),
                SummaryHelp(id: 'scope', child: Text(_scope(_displayed!))),
                if (_data?['generated_at'] != null)
                  SummaryHelp(
                    id: 'updated',
                    child: Text('Updated: ${_data!['generated_at']}'),
                  ),
                const SizedBox(height: 12),
                _wrap([
                  _card(
                    'Reports',
                    _number(metrics, 'submitted_report_count'),
                    'reports',
                  ),
                  _card(
                    'Visits',
                    _number(metrics, 'submitted_visit_count'),
                    'visits',
                  ),
                  _card(
                    'Doctors visited',
                    _number(metrics, 'distinct_doctors_with_submitted_visits'),
                    'doctors',
                  ),
                  _card(
                    'Pharmacies visited',
                    _number(
                      metrics,
                      'distinct_pharmacies_with_submitted_visits',
                    ),
                    'pharmacies',
                  ),
                ], width: 180),
                const SummaryHelp(
                  id: 'distinct_note',
                  child: Text(
                    'Doctors and pharmacies visited are distinct customer counts.',
                  ),
                ),
                ExpansionTile(
                  key: const PageStorageKey('summary-details'),
                  title: const SummaryHelp(
                    id: 'details',
                    child: Text('More details'),
                  ),
                  children: [
                    for (final item in {
                      'Draft reports': 'draft_reports',
                      'Doctor reports': 'doctor_submitted_report_count',
                      'Pharmacy reports': 'pharmacy_submitted_report_count',
                      'Doctor visits': 'doctor_visit_count',
                      'Pharmacy visits': 'pharmacy_visit_count',
                    }.entries)
                      SummaryHelp(
                        id: const {
                          'Draft reports': 'drafts',
                          'Doctor reports': 'doctor_reports',
                          'Pharmacy reports': 'pharmacy_reports',
                          'Doctor visits': 'doctor_visits',
                          'Pharmacy visits': 'pharmacy_visits',
                        }[item.key]!,
                        child: Text(
                          '${item.key}: ${_number(metrics, item.value)}',
                        ),
                      ),
                    SummaryHelp(
                      id: 'all_records',
                      child: Text(
                        'Submitted + draft records: ${_number(metrics, 'submitted_report_count') + _number(metrics, 'draft_reports')}',
                      ),
                    ),
                    SummaryHelp(
                      id: 'representatives',
                      child: Text(
                        'Representatives: ${_representatives.length}',
                      ),
                    ),
                    SummaryHelp(
                      id: 'no_recorded_for_days',
                      child: Text(
                        'No recorded visit for ${_coverage['not_visited_days']} days: ${_coverage['no_recorded_for_days']}',
                      ),
                    ),
                    SummaryHelp(
                      id: 'no_recorded_reports',
                      child: Text(
                        'No recorded history: ${_coverage['no_recorded_reports']}',
                      ),
                    ),
                    for (final row in (_data!['results'] as List))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SummaryHelp(
                              id: 'rep_name',
                              child: Text(
                                '${row['representative_name'] ?? 'Name not available'}',
                              ),
                            ),
                            SummaryHelp(
                              id: 'manager',
                              child: Text(
                                'Manager: ${row['manager_name'] ?? 'Not available'}',
                              ),
                            ),
                            SummaryHelp(
                              id: 'rep_reports',
                              child: Text(
                                '${row['completed_reports_count']} reports',
                              ),
                            ),
                            SummaryHelp(
                              id: 'rep_visits',
                              child: Text(
                                '${row['completed_visits_count']} visits',
                              ),
                            ),
                            SummaryHelp(
                              id: 'rep_drafts',
                              child: Text(
                                '${row['draft_reports_count']} drafts',
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                ExpansionTile(
                  key: const PageStorageKey('summary-help'),
                  title: const SummaryHelp(
                    id: 'counting',
                    child: Text('How visits are counted'),
                  ),
                  children: const [
                    Padding(
                      padding: EdgeInsets.all(12),
                      child: SummaryHelp(
                        id: 'counting_note',
                        child: Text(
                          'Submitted reports represent workflow visits, not independently verified physical visits. Reports for the same customer type, customer ID, effective report-owner representative and visit date count as one visit. Raw reports are counted separately. Gifts are excluded. Reports without exactly one linked customer or a resolvable owner remain in raw in-range totals but are excluded from visits. Missing dates and owners are never fabricated. Weeks run Monday to Sunday, clipped to the selected period.',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              TabBar(
                controller: _tabs,
                tabs: [
                  Tab(
                    height: 64 * MediaQuery.textScalerOf(context).scale(1),
                    child: SummaryHelp(id: 'activity', child: Text('Activity')),
                  ),
                  Tab(
                    height: 64 * MediaQuery.textScalerOf(context).scale(1),
                    child: SummaryHelp(id: 'coverage', child: Text('Coverage')),
                  ),
                ],
                onTap: (tab) {
                  setState(() => _tab = tab);
                  if (tab == 1 &&
                      _coverage['details_loaded'] == false &&
                      !_loading) {
                    _load();
                  }
                },
              ),
              if (_data != null) _tab == 0 ? _activity() : _coveragePanel(),
            ],
          ),
        ),
      ),
    );
  }
}
