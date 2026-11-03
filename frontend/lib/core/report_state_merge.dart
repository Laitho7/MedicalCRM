class ReportStateMergeStore {
  final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
  final Map<int, int> _localVersions = <int, int>{};
  final Map<int, bool?> _localRead = <int, bool?>{};
  final Map<int, bool?> _localBookmarked = <int, bool?>{};
  int version = 0;

  int captureVersion() => version;

  void remove(int id) {
    rows.removeWhere((row) => _id(row) == id);
  }

  void confirmLocalState(int id, {bool? isRead, bool? isBookmarked}) {
    version++;
    _localVersions[id] = version;
    if (isRead != null) _localRead[id] = isRead;
    if (isBookmarked != null) _localBookmarked[id] = isBookmarked;
    _applyLocalState(_find(id));
  }

  List<Map<String, dynamic>> mergePage(
    Iterable<Map<String, dynamic>> incoming, {
    required bool reset,
    required int requestVersion,
    bool prepend = false,
  }) {
    final previousById = <int, Map<String, dynamic>>{};
    for (final row in rows) {
      final id = _id(row);
      if (id != null) previousById[id] = row;
    }
    final byId = <int, Map<String, dynamic>>{};
    if (!reset && !prepend) {
      byId.addAll(previousById);
    }
    for (final raw in incoming) {
      final id = _id(raw);
      if (id == null) continue;
      final row = Map<String, dynamic>.from(raw);
      final previous = previousById[id];
      if (previous != null) {
        if (!row.containsKey('is_read') || row['is_read'] == null) {
          row['is_read'] = previous['is_read'];
        }
        if (!row.containsKey('is_bookmarked') || row['is_bookmarked'] == null) {
          row['is_bookmarked'] = previous['is_bookmarked'];
        }
      }
      if ((_localVersions[id] ?? 0) > requestVersion) {
        _applyLocalState(row, id: id);
      }
      byId[id] = row;
    }
    if (prepend) {
      for (final row in rows) {
        final id = _id(row);
        if (id != null && !byId.containsKey(id)) byId[id] = row;
      }
    }
    rows
      ..clear()
      ..addAll(byId.values);
    return rows;
  }

  /// Reconciles rows already loaded in the report list without changing their
  /// order or adding rows that were not already visible to the user.
  ///
  /// The list endpoint is paginated, so a background page-one response cannot
  /// be treated as a replacement for all loaded pages. When the response is a
  /// complete result set (the server says there is no next page), rows absent
  /// from it are no longer authorized/matching and can safely be removed.
  List<Map<String, dynamic>> reconcileVisiblePage(
    Iterable<Map<String, dynamic>> incoming, {
    required int requestVersion,
    bool complete = false,
  }) {
    final incomingById = <int, Map<String, dynamic>>{};
    for (final raw in incoming) {
      final id = _id(raw);
      if (id != null) incomingById[id] = raw;
    }

    for (final current in rows) {
      final id = _id(current);
      final raw = id == null ? null : incomingById[id];
      if (raw == null) continue;
      final updated = Map<String, dynamic>.from(raw);
      if (!updated.containsKey('is_read') || updated['is_read'] == null) {
        updated['is_read'] = current['is_read'];
      }
      if (!updated.containsKey('is_bookmarked') ||
          updated['is_bookmarked'] == null) {
        updated['is_bookmarked'] = current['is_bookmarked'];
      }
      if ((_localVersions[id] ?? 0) > requestVersion) {
        _applyLocalState(updated, id: id);
      }
      // Keep the map identity stable so any stateful card keyed by report ID
      // remains attached to the same report during polling.
      current
        ..clear()
        ..addAll(updated);
    }

    if (complete) {
      rows.removeWhere((row) {
        final id = _id(row);
        return id == null || !incomingById.containsKey(id);
      });
    }
    return rows;
  }

  Map<String, dynamic>? _find(int id) {
    for (final row in rows) {
      if (_id(row) == id) return row;
    }
    return null;
  }

  void _applyLocalState(Map<String, dynamic>? row, {int? id}) {
    if (row == null) return;
    final reportId = id ?? _id(row);
    if (reportId == null) return;
    if (_localRead.containsKey(reportId)) row['is_read'] = _localRead[reportId];
    if (_localBookmarked.containsKey(reportId)) {
      row['is_bookmarked'] = _localBookmarked[reportId];
    }
  }

  int? _id(Map<String, dynamic> row) {
    final value = row['id'];
    return value is int ? value : int.tryParse(value?.toString() ?? '');
  }
}
