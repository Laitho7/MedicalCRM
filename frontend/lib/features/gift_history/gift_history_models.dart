import '../../core/api_response_parser.dart';

enum GiftHistoryDateFilter { all, thisMonth, lastThreeMonths, thisYear, custom }

enum GiftHistoryStatusFilter { all, delivered, pending, overdue }

class GiftHistoryTarget {
  const GiftHistoryTarget._({
    required this.doctorId,
    required this.pharmacyId,
    required this.customerName,
  }) : assert((doctorId == null) != (pharmacyId == null));

  const GiftHistoryTarget.doctor({
    required int id,
    required String customerName,
  }) : this._(doctorId: id, pharmacyId: null, customerName: customerName);

  const GiftHistoryTarget.pharmacy({
    required int id,
    required String customerName,
  }) : this._(doctorId: null, pharmacyId: id, customerName: customerName);

  final int? doctorId;
  final int? pharmacyId;
  final String customerName;

  String get giftsPath => doctorId != null
      ? '/gifts/?doctor_id=$doctorId'
      : '/gifts/?pharmacy_id=$pharmacyId';

  bool get isDoctor => doctorId != null;
}

class GiftOccurrence {
  const GiftOccurrence({
    required this.id,
    required this.giftType,
    required this.giftDate,
    required this.createdAt,
    required this.delivered,
    required this.isPeriodic,
    required this.recurrence,
    required this.notes,
    this.cancelled = false,
  });

  final int? id;
  final String giftType;
  final DateTime giftDate;
  final DateTime? createdAt;
  final bool delivered;
  final bool isPeriodic;
  final String? recurrence;
  final String notes;
  final bool cancelled;

  factory GiftOccurrence.fromJson(Map<String, dynamic> data) {
    final rawType = data['gift_type'];
    final rawDate = data['gift_date'];
    if (rawType is! String || rawDate is! String) {
      throw const ApiResponseFormatException();
    }
    final parsedDate = DateTime.tryParse(rawDate);
    if (parsedDate == null) throw const ApiResponseFormatException();
    final rawCreatedAt = data['created_at'];
    final createdAt = rawCreatedAt == null
        ? null
        : rawCreatedAt is String
        ? DateTime.tryParse(rawCreatedAt)
        : null;
    if (rawCreatedAt != null && createdAt == null) {
      throw const ApiResponseFormatException();
    }
    final rawRecurrence =
        data['recurrence_display'] ?? data['recurrence_frequency'];
    if (rawRecurrence != null && rawRecurrence is! String) {
      throw const ApiResponseFormatException();
    }
    final rawNotes = data['notes'];
    if (rawNotes != null && rawNotes is! String) {
      throw const ApiResponseFormatException();
    }
    return GiftOccurrence(
      id: apiInt(data['id']),
      giftType: rawType,
      giftDate: DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
      createdAt: createdAt,
      delivered: data['delivered'] == true,
      isPeriodic: data['is_periodic'] == true,
      recurrence: rawRecurrence as String?,
      notes: (rawNotes as String?)?.trim() ?? '',
      cancelled: data['cancelled'] == true,
    );
  }
}

List<GiftOccurrence> parseGiftOccurrencesBody(String body) {
  final gifts = decodeApiListBody(body).map(GiftOccurrence.fromJson).toList();
  sortGiftOccurrences(gifts);
  return gifts;
}

void sortGiftOccurrences(List<GiftOccurrence> gifts) {
  gifts.sort((left, right) {
    final dateComparison = right.giftDate.compareTo(left.giftDate);
    if (dateComparison != 0) return dateComparison;
    final leftCreated = left.createdAt;
    final rightCreated = right.createdAt;
    if (leftCreated != null || rightCreated != null) {
      if (leftCreated == null) return 1;
      if (rightCreated == null) return -1;
      final createdComparison = rightCreated.compareTo(leftCreated);
      if (createdComparison != 0) return createdComparison;
    }
    return (right.id ?? -1).compareTo(left.id ?? -1);
  });
}

List<GiftOccurrence> filterGiftOccurrences(
  List<GiftOccurrence> gifts,
  GiftHistoryDateFilter dateFilter,
  GiftHistoryStatusFilter statusFilter, {
  required DateTime now,
  GiftDateRange? customRange,
}) {
  final today = DateTime(now.year, now.month, now.day);
  DateTime? start;
  DateTime? end;
  switch (dateFilter) {
    case GiftHistoryDateFilter.all:
      break;
    case GiftHistoryDateFilter.thisMonth:
      start = DateTime(today.year, today.month);
      end = today;
      break;
    case GiftHistoryDateFilter.lastThreeMonths:
      start = DateTime(today.year, today.month - 2);
      end = today;
      break;
    case GiftHistoryDateFilter.thisYear:
      start = DateTime(today.year);
      end = today;
      break;
    case GiftHistoryDateFilter.custom:
      if (customRange != null && !customRange.start.isAfter(customRange.end)) {
        start = dateOnly(customRange.start);
        end = dateOnly(customRange.end);
      }
      break;
  }
  return gifts.where((gift) {
    final matchesDate =
        (start == null || !gift.giftDate.isBefore(start)) &&
        (end == null || !gift.giftDate.isAfter(end));
    final matchesStatus = switch (statusFilter) {
      GiftHistoryStatusFilter.all => true,
      GiftHistoryStatusFilter.delivered => gift.delivered,
      GiftHistoryStatusFilter.pending => !gift.delivered,
      GiftHistoryStatusFilter.overdue =>
        !gift.delivered && !gift.cancelled && gift.giftDate.isBefore(today),
    };
    return matchesDate && matchesStatus;
  }).toList();
}

class GiftDateRange {
  const GiftDateRange({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
}

DateTime dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

String giftDateText(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
