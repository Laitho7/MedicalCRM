import '../../core/api_response_parser.dart';

class ImportCountSummary {
  const ImportCountSummary({
    required this.total,
    required this.ready,
    required this.existing,
  });

  final int total;
  final int ready;
  final int existing;

  factory ImportCountSummary.fromJson(dynamic value) {
    final data = asApiMap(value);
    return ImportCountSummary(
      total: requiredApiInt(data['total']),
      ready: requiredApiInt(data['ready']),
      existing: requiredApiInt(data['existing']),
    );
  }
}

class ImportValidationError {
  const ImportValidationError({
    required this.sheet,
    required this.row,
    required this.column,
    required this.message,
  });

  final String? sheet;
  final int? row;
  final String? column;
  final String message;

  factory ImportValidationError.fromJson(dynamic value) {
    final data = asApiMap(value);
    final message = data['message'];
    if (message is! String || message.trim().isEmpty) {
      throw const ApiResponseFormatException();
    }
    return ImportValidationError(
      sheet: _optionalString(data['sheet']),
      row: data['row'] == null ? null : requiredApiInt(data['row']),
      column: _optionalString(data['column']),
      message: message,
    );
  }

  String get location {
    final parts = <String>[];
    if (sheet != null) parts.add(sheet!);
    if (row != null) parts.add('row $row');
    if (column != null) parts.add(column!);
    return parts.join(' • ');
  }
}

class ImportPreviewRow {
  const ImportPreviewRow({
    required this.sourceRow,
    required this.data,
    required this.status,
  });

  final int sourceRow;
  final Map<String, dynamic> data;
  final String status;

  factory ImportPreviewRow.fromJson(dynamic value) {
    final row = asApiMap(value);
    final status = row['status'];
    if (status is! String ||
        !{'ready', 'existing', 'invalid'}.contains(status)) {
      throw const ApiResponseFormatException();
    }
    return ImportPreviewRow(
      sourceRow: requiredApiInt(row['source_row']),
      data: asApiMap(row['data']),
      status: status,
    );
  }

  String get name => _display(data['name']);
  String get area => _display(data['area']);
  String get representative => _display(data['representative_username']);
  String? get nearestPharmacy => _optionalString(data['nearest_pharmacy_name']);
}

class CustomerImportPreview {
  const CustomerImportPreview({
    required this.success,
    required this.canImport,
    required this.fileName,
    required this.pharmacies,
    required this.doctors,
    required this.newAreas,
    required this.pharmacyRows,
    required this.doctorRows,
    required this.errors,
  });

  final bool success;
  final bool canImport;
  final String fileName;
  final ImportCountSummary pharmacies;
  final ImportCountSummary doctors;
  final List<String> newAreas;
  final List<ImportPreviewRow> pharmacyRows;
  final List<ImportPreviewRow> doctorRows;
  final List<ImportValidationError> errors;

  factory CustomerImportPreview.fromBody(String body) {
    final root = decodeApiMap(body);
    if (root['success'] is! bool ||
        root['can_import'] is! bool ||
        root['file_name'] is! String) {
      throw const ApiResponseFormatException();
    }
    final summary = asApiMap(root['summary']);
    final rows = asApiMap(root['rows']);
    return CustomerImportPreview(
      success: root['success'] as bool,
      canImport: root['can_import'] as bool,
      fileName: root['file_name'] as String,
      pharmacies: ImportCountSummary.fromJson(summary['pharmacies']),
      doctors: ImportCountSummary.fromJson(summary['doctors']),
      newAreas: _stringList(root['new_areas']),
      pharmacyRows: _rowList(rows['pharmacies']),
      doctorRows: _rowList(rows['doctors']),
      errors: _errorList(root['errors']),
    );
  }
}

class CustomerImportResult {
  const CustomerImportResult({
    required this.areasCreated,
    required this.pharmaciesCreated,
    required this.doctorsCreated,
    required this.pharmaciesSkipped,
    required this.doctorsSkipped,
  });

  final int areasCreated;
  final int pharmaciesCreated;
  final int doctorsCreated;
  final int pharmaciesSkipped;
  final int doctorsSkipped;

  factory CustomerImportResult.fromBody(String body) {
    final root = decodeApiMap(body);
    if (root['success'] != true) throw const ApiResponseFormatException();
    final created = asApiMap(root['created']);
    final skipped = asApiMap(root['skipped_existing']);
    return CustomerImportResult(
      areasCreated: requiredApiInt(created['areas']),
      pharmaciesCreated: requiredApiInt(created['pharmacies']),
      doctorsCreated: requiredApiInt(created['doctors']),
      pharmaciesSkipped: requiredApiInt(skipped['pharmacies']),
      doctorsSkipped: requiredApiInt(skipped['doctors']),
    );
  }
}

List<ImportPreviewRow> _rowList(dynamic value) {
  if (value is! List) throw const ApiResponseFormatException();
  return value.map(ImportPreviewRow.fromJson).toList(growable: false);
}

List<ImportValidationError> _errorList(dynamic value) {
  if (value is! List) throw const ApiResponseFormatException();
  return value.map(ImportValidationError.fromJson).toList(growable: false);
}

List<String> _stringList(dynamic value) {
  if (value is! List || value.any((item) => item is! String)) {
    throw const ApiResponseFormatException();
  }
  return value.cast<String>().toList(growable: false);
}

String? _optionalString(dynamic value) {
  if (value == null) return null;
  if (value is! String) throw const ApiResponseFormatException();
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _display(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? 'Not provided' : text;
}
