import '../../core/api_response_parser.dart';

enum ReportHistoryFilter { all, thisMonth, lastThreeMonths, thisYear, custom }

enum ReportReadFilter { all, unread, read }

class ReportReadStateChange {
  const ReportReadStateChange({required this.reportId, required this.isRead});

  final int reportId;
  final bool isRead;

  @override
  bool operator ==(Object other) =>
      other is ReportReadStateChange &&
      other.reportId == reportId &&
      other.isRead == isRead;

  @override
  int get hashCode => Object.hash(reportId, isRead);
}

class ReportHistoryTarget {
  const ReportHistoryTarget._({
    required this.doctorId,
    required this.pharmacyId,
    required this.customerName,
  }) : assert((doctorId == null) != (pharmacyId == null));

  const ReportHistoryTarget.doctor({
    required int id,
    required String customerName,
  }) : this._(doctorId: id, pharmacyId: null, customerName: customerName);

  const ReportHistoryTarget.pharmacy({
    required int id,
    required String customerName,
  }) : this._(doctorId: null, pharmacyId: id, customerName: customerName);

  final int? doctorId;
  final int? pharmacyId;
  final String customerName;

  String get reportsPath => doctorId != null
      ? '/reports/?doctor_id=$doctorId'
      : '/reports/?pharmacy_id=$pharmacyId';

  bool get isDoctor => doctorId != null;
}

class CompletedVisitReport {
  const CompletedVisitReport({
    required this.id,
    required this.visitDate,
    required this.createdAt,
    required this.text,
    required this.customerName,
    this.customerType,
    this.isRead = false,
  });

  final int? id;
  final DateTime visitDate;
  final DateTime? createdAt;
  final String text;
  final String? customerName;
  final String? customerType;
  final bool isRead;

  CompletedVisitReport copyWith({bool? isRead}) => CompletedVisitReport(
    id: id,
    visitDate: visitDate,
    createdAt: createdAt,
    text: text,
    customerName: customerName,
    customerType: customerType,
    isRead: isRead ?? this.isRead,
  );

  factory CompletedVisitReport.fromJson(Map<String, dynamic> data) {
    final rawDate = data['visit_date'];
    final text = data['report'];
    if (rawDate is! String || text is! String) {
      throw const ApiResponseFormatException();
    }
    final visitDate = DateTime.tryParse(rawDate);
    if (visitDate == null) throw const ApiResponseFormatException();
    final rawCreatedAt = data['created_at'];
    final createdAt = rawCreatedAt == null
        ? null
        : rawCreatedAt is String
        ? DateTime.tryParse(rawCreatedAt)
        : null;
    if (rawCreatedAt != null && createdAt == null) {
      throw const ApiResponseFormatException();
    }
    final rawCustomerName = data['customer_name'];
    if (rawCustomerName != null && rawCustomerName is! String) {
      throw const ApiResponseFormatException();
    }
    final rawCustomerType = data['customer_type'];
    if (rawCustomerType != null && rawCustomerType is! String) {
      throw const ApiResponseFormatException();
    }
    final rawIsRead = data['is_read'];
    if (rawIsRead != null && rawIsRead is! bool) {
      throw const ApiResponseFormatException();
    }
    return CompletedVisitReport(
      id: apiInt(data['id']),
      visitDate: DateTime(visitDate.year, visitDate.month, visitDate.day),
      createdAt: createdAt,
      text: text,
      customerName: rawCustomerName as String?,
      customerType: rawCustomerType as String?,
      isRead: rawIsRead as bool? ?? false,
    );
  }
}

List<CompletedVisitReport> filterCompletedReportsByReadState(
  List<CompletedVisitReport> reports,
  ReportReadFilter filter,
) {
  if (filter == ReportReadFilter.all) return List.of(reports);
  final read = filter == ReportReadFilter.read;
  return reports.where((report) => report.isRead == read).toList();
}

List<CompletedVisitReport> parseCompletedReportsBody(String body) {
  final rows = decodeApiListBody(body);
  final reports = rows
      .where((row) => row['is_draft'] != true)
      .map(CompletedVisitReport.fromJson)
      .toList();
  sortCompletedReports(reports);
  return reports;
}

void sortCompletedReports(List<CompletedVisitReport> reports) {
  reports.sort((left, right) {
    final dateComparison = right.visitDate.compareTo(left.visitDate);
    if (dateComparison != 0) return dateComparison;
    final leftCreated = left.createdAt;
    final rightCreated = right.createdAt;
    if (leftCreated == null && rightCreated == null) return 0;
    if (leftCreated == null) return 1;
    if (rightCreated == null) return -1;
    return rightCreated.compareTo(leftCreated);
  });
}

List<CompletedVisitReport> filterCompletedReports(
  List<CompletedVisitReport> reports,
  ReportHistoryFilter filter, {
  required DateTime now,
  DateTimeRangeValue? customRange,
}) {
  if (filter == ReportHistoryFilter.all) return List.of(reports);
  final today = DateTime(now.year, now.month, now.day);
  late DateTime start;
  late DateTime end;
  switch (filter) {
    case ReportHistoryFilter.all:
      return List.of(reports);
    case ReportHistoryFilter.thisMonth:
      start = DateTime(today.year, today.month);
      end = today;
      break;
    case ReportHistoryFilter.lastThreeMonths:
      start = DateTime(today.year, today.month - 2);
      end = today;
      break;
    case ReportHistoryFilter.thisYear:
      start = DateTime(today.year);
      end = today;
      break;
    case ReportHistoryFilter.custom:
      if (customRange == null) return List.of(reports);
      start = customRange.start;
      end = customRange.end;
      break;
  }
  return reports.where((report) {
    final date = report.visitDate;
    return !date.isBefore(start) && !date.isAfter(end);
  }).toList();
}

class DateTimeRangeValue {
  const DateTimeRangeValue({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
}

String reportDateText(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
