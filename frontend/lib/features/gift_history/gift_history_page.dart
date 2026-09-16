import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import 'gift_history_models.dart';

typedef GiftDateRangePicker =
    Future<GiftDateRange?> Function(
      BuildContext context,
      GiftDateRange? initialRange,
    );

Future<List<GiftOccurrence>> loadGiftOccurrences(
  ApiClient client,
  GiftHistoryTarget target,
) async {
  final response = await client.get(target.giftsPath);
  if (response.statusCode != 200) throw const _GiftLoadException();
  return parseGiftOccurrencesBody(response.body);
}

class LatestGiftsCard extends StatefulWidget {
  LatestGiftsCard({
    super.key,
    required this.gifts,
    required this.target,
    required this.onChanged,
    required this.onViewAll,
    ApiClient? client,
  }) : client = client ?? apiClient;

  final Future<List<GiftOccurrence>> gifts;
  final GiftHistoryTarget target;
  final VoidCallback onChanged;
  final VoidCallback onViewAll;
  final ApiClient client;

  @override
  State<LatestGiftsCard> createState() => _LatestGiftsCardState();
}

class _LatestGiftsCardState extends State<LatestGiftsCard> {
  final Set<int> _deliveringIds = {};

  Future<void> _markDelivered(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark as delivered?'),
        content: const Text('This gift will be recorded as delivered.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deliveringIds.add(id));
    try {
      final response = await widget.client.patch(
        '/gifts/$id/',
        body: {'delivered': true},
      );
      if (response.statusCode != 200) throw const _GiftLoadException();
      if (mounted) widget.onChanged();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not mark the gift delivered.')),
      );
    } finally {
      if (mounted) setState(() => _deliveringIds.remove(id));
    }
  }

  Future<void> _cancelGift(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move gift to Recycle Bin?'),
        content: const Text(
          'This gift will be cancelled and moved to the Recycle Bin. It will not be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Recycle Bin'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deliveringIds.add(id));
    try {
      final response = await widget.client.delete('/gifts/$id/');
      if (response.statusCode != 204) throw const _GiftLoadException();
      if (mounted) widget.onChanged();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not move the gift to the Recycle Bin.')),
        );
      }
    } finally {
      if (mounted) setState(() => _deliveringIds.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Gifts', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          FutureBuilder<List<GiftOccurrence>>(
            future: widget.gifts,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Text(
                  'Could not load gifts.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                );
              }
              final gifts = List<GiftOccurrence>.of(snapshot.data ?? const []);
              sortGiftOccurrences(gifts);
              if (gifts.isEmpty) return const Text('No gifts yet.');
              return Column(
                children: [
                  for (final gift in gifts.take(3))
                    GiftOccurrenceTile(
                      gift: gift,
                      delivering:
                          gift.id != null && _deliveringIds.contains(gift.id),
                      onMarkDelivered: gift.id == null
                          ? null
                          : () => _markDelivered(gift.id!),
                      onCancel: gift.id == null || gift.delivered || gift.cancelled
                          ? null
                          : () => _cancelGift(gift.id!),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key(
                        widget.target.isDoctor
                            ? 'view-all-doctor-gifts'
                            : 'view-all-pharmacy-gifts',
                      ),
                      onPressed: widget.onViewAll,
                      icon: const Icon(Icons.history),
                      label: Text('View all gifts (${gifts.length})'),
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

class GiftHistoryPage extends StatefulWidget {
  GiftHistoryPage({
    super.key,
    required this.target,
    ApiClient? client,
    DateTime Function()? now,
    GiftDateRangePicker? dateRangePicker,
  }) : client = client ?? apiClient,
       now = now ?? DateTime.now,
       dateRangePicker = dateRangePicker ?? _showDateRange;

  final GiftHistoryTarget target;
  final ApiClient client;
  final DateTime Function() now;
  final GiftDateRangePicker dateRangePicker;

  @override
  State<GiftHistoryPage> createState() => _GiftHistoryPageState();
}

class _GiftHistoryPageState extends State<GiftHistoryPage> {
  List<GiftOccurrence>? _gifts;
  String? _error;
  bool _loading = true;
  final Set<int> _deliveringIds = {};
  GiftHistoryDateFilter _dateFilter = GiftHistoryDateFilter.all;
  GiftHistoryStatusFilter _statusFilter = GiftHistoryStatusFilter.all;
  GiftDateRange? _customRange;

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
      final gifts = await loadGiftOccurrences(widget.client, widget.target);
      if (!mounted) return;
      setState(() {
        _gifts = gifts;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load gift history.';
      });
    }
  }

  Future<void> _selectDateFilter(GiftHistoryDateFilter filter) async {
    if (filter != GiftHistoryDateFilter.custom) {
      setState(() => _dateFilter = filter);
      return;
    }
    final range = await widget.dateRangePicker(context, _customRange);
    if (range == null || !mounted) return;
    if (range.start.isAfter(range.end)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Start date must be before end date.')),
      );
      return;
    }
    setState(() {
      _customRange = GiftDateRange(
        start: dateOnly(range.start),
        end: dateOnly(range.end),
      );
      _dateFilter = GiftHistoryDateFilter.custom;
    });
  }

  Future<void> _markDelivered(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark as delivered?'),
        content: const Text('This gift will be recorded as delivered.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deliveringIds.add(id));
    try {
      final response = await widget.client.patch(
        '/gifts/$id/',
        body: {'delivered': true},
      );
      if (response.statusCode != 200) throw const _GiftLoadException();
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not mark the gift delivered.')),
      );
    } finally {
      if (mounted) setState(() => _deliveringIds.remove(id));
    }
  }

  Future<void> _cancelGift(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move gift to Recycle Bin?'),
        content: const Text(
          'This gift will be cancelled and moved to the Recycle Bin. It will not be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Recycle Bin'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deliveringIds.add(id));
    try {
      final response = await widget.client.delete('/gifts/$id/');
      if (response.statusCode != 204) throw const _GiftLoadException();
      await _load();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not move the gift to the Recycle Bin.'),
          ),
        );
    } finally {
      if (mounted) setState(() => _deliveringIds.remove(id));
    }
  }

  List<GiftOccurrence> get _filtered => filterGiftOccurrences(
    _gifts ?? const [],
    _dateFilter,
    _statusFilter,
    now: widget.now(),
    customRange: _customRange,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Gifts - ${widget.target.customerName}'),
      actions: [
        IconButton(
          key: const Key('open-gift-recycle-bin'),
          tooltip: 'Gift Recycle Bin',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RepresentativeGiftRecycleBinPage(
                target: widget.target,
                client: widget.client,
              ),
            ),
          ),
        ),
      ],
    ),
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
                  children: GiftHistoryDateFilter.values
                      .map(
                        (filter) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            key: Key('gift-date-${filter.name}'),
                            label: Text(_dateFilterLabel(filter)),
                            selected: _dateFilter == filter,
                            onSelected: (_) => _selectDateFilter(filter),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              if (_customRange != null &&
                  _dateFilter == GiftHistoryDateFilter.custom)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${giftDateText(_customRange!.start)} – '
                      '${giftDateText(_customRange!.end)}',
                    ),
                  ),
                ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Row(
                  children: GiftHistoryStatusFilter.values
                      .map(
                        (filter) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            key: Key('gift-status-${filter.name}'),
                            label: Text(_statusFilterLabel(filter)),
                            selected: _statusFilter == filter,
                            onSelected: (_) =>
                                setState(() => _statusFilter = filter),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              Expanded(child: _buildList()),
            ],
          ),
  );

  Widget _buildList() {
    final filtered = _filtered;
    if (filtered.isEmpty) {
      return Center(
        child: Text(
          (_gifts ?? const []).isEmpty
              ? 'No gifts yet.'
              : 'No gifts match these filters.',
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        key: const Key('gift-history-list'),
        padding: const EdgeInsets.all(12),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final gift = filtered[index];
          return Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: GiftOccurrenceTile(
                gift: gift,
                delivering: gift.id != null && _deliveringIds.contains(gift.id),
                onMarkDelivered: gift.id == null
                    ? null
                    : () => _markDelivered(gift.id!),
                onCancel: gift.id == null || gift.delivered || gift.cancelled
                    ? null
                    : () => _cancelGift(gift.id!),
              ),
            ),
          );
        },
      ),
    );
  }
}

class RepresentativeGiftRecycleBinPage extends StatefulWidget {
  const RepresentativeGiftRecycleBinPage({
    super.key,
    required this.target,
    required this.client,
  });

  final GiftHistoryTarget target;
  final ApiClient client;

  @override
  State<RepresentativeGiftRecycleBinPage> createState() =>
      _RepresentativeGiftRecycleBinPageState();
}

class _RepresentativeGiftRecycleBinPageState
    extends State<RepresentativeGiftRecycleBinPage> {
  late Future<List<GiftOccurrence>> _gifts;

  @override
  void initState() {
    super.initState();
    _gifts = _load();
  }

  Future<List<GiftOccurrence>> _load() async {
    final path = '${widget.target.giftsPath}&trashed=true';
    final response = await widget.client.get(path);
    if (response.statusCode != 200) throw const _GiftLoadException();
    return parseGiftOccurrencesBody(response.body);
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _restore(int id) async {
    final response = await widget.client.patch(
      '/gifts/$id/',
      body: {'cancelled': false},
    );
    if (!mounted) return;
    if (response.statusCode != 200) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not restore gift.')));
      return;
    }
    setState(() => _gifts = _load());
  }

  Future<void> _delete(int id) async {
    if (!await _confirm(
      'Delete permanently?',
      'This permanently deletes only this trashed undelivered gift.',
    ))
      return;
    final response = await widget.client.delete('/gifts/$id/?permanent=true');
    if (!mounted) return;
    if (response.statusCode != 204) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not permanently delete gift.')),
      );
      return;
    }
    setState(() => _gifts = _load());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Gift Recycle Bin')),
    body: FutureBuilder<List<GiftOccurrence>>(
      future: _gifts,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError)
          return Center(child: Text('Could not load recycle bin.'));
        final gifts = snapshot.data ?? const <GiftOccurrence>[];
        if (gifts.isEmpty)
          return const Center(child: Text('Recycle bin is empty.'));
        return ListView.builder(
          itemCount: gifts.length,
          itemBuilder: (context, index) {
            final gift = gifts[index];
            if (gift.id == null) return const SizedBox.shrink();
            return ListTile(
              title: Text(gift.giftType),
              subtitle: Text('Cancelled · ${giftDateText(gift.giftDate)}'),
              trailing: Wrap(
                children: [
                  TextButton(
                    onPressed: () => _restore(gift.id!),
                    child: const Text('Restore'),
                  ),
                  IconButton(
                    onPressed: () => _delete(gift.id!),
                    icon: const Icon(Icons.delete_forever),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

class GiftOccurrenceTile extends StatelessWidget {
  const GiftOccurrenceTile({
    super.key,
    required this.gift,
    required this.delivering,
    required this.onMarkDelivered,
    this.onCancel,
  });

  final GiftOccurrence gift;
  final bool delivering;
  final VoidCallback? onMarkDelivered;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                gift.giftType,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            Text(
              gift.delivered
                  ? 'Delivered'
                  : gift.cancelled
                  ? 'Cancelled'
                  : gift.giftDate.isBefore(DateTime.now())
                  ? 'Overdue'
                  : 'Pending',
              style: TextStyle(
                color: gift.delivered
                    ? Colors.green
                    : gift.cancelled
                    ? Colors.grey
                    : gift.giftDate.isBefore(DateTime.now())
                    ? Colors.red
                    : Colors.orange,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text('Gift date: ${giftDateText(gift.giftDate)}'),
        if (gift.isPeriodic)
          Text(
            'Recurrence: ${gift.recurrence?.trim().isNotEmpty == true ? gift.recurrence : '-'}',
          ),
        if (gift.notes.isNotEmpty) Text('Notes: ${gift.notes}'),
        if (!gift.delivered &&
            !gift.cancelled &&
            gift.id != null &&
            onMarkDelivered != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: delivering ? null : onMarkDelivered,
            icon: delivering
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline),
            label: Text(delivering ? 'Marking...' : 'Mark Delivered'),
          ),
        ],
        if (!gift.delivered && !gift.cancelled && onCancel != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              onPressed: delivering ? null : onCancel,
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Cancel Gift'),
            ),
          ),
        const Divider(),
      ],
    ),
  );
}

Future<GiftDateRange?> _showDateRange(
  BuildContext context,
  GiftDateRange? initialRange,
) async {
  final selected = await showDateRangePicker(
    context: context,
    firstDate: DateTime(2000),
    lastDate: DateTime.now(),
    initialDateRange: initialRange == null
        ? null
        : DateTimeRange(start: initialRange.start, end: initialRange.end),
  );
  return selected == null
      ? null
      : GiftDateRange(start: selected.start, end: selected.end);
}

String _dateFilterLabel(GiftHistoryDateFilter filter) => switch (filter) {
  GiftHistoryDateFilter.all => 'All',
  GiftHistoryDateFilter.thisMonth => 'This month',
  GiftHistoryDateFilter.lastThreeMonths => 'Last 3 months',
  GiftHistoryDateFilter.thisYear => 'This year',
  GiftHistoryDateFilter.custom => 'Custom',
};

String _statusFilterLabel(GiftHistoryStatusFilter filter) => switch (filter) {
  GiftHistoryStatusFilter.all => 'All',
  GiftHistoryStatusFilter.delivered => 'Delivered',
  GiftHistoryStatusFilter.pending => 'Pending',
  GiftHistoryStatusFilter.overdue => 'Overdue',
};

class _GiftLoadException implements Exception {
  const _GiftLoadException();
}
