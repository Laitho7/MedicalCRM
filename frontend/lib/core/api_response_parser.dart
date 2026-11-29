import 'dart:convert';

class ApiResponseFormatException implements Exception {
  const ApiResponseFormatException();

  static const message =
      'The server returned an invalid response. Please try again.';

  @override
  String toString() => message;
}

dynamic decodeApiJson(String responseBody) {
  try {
    return jsonDecode(responseBody);
  } on FormatException {
    throw const ApiResponseFormatException();
  }
}

Map<String, dynamic> asApiMap(dynamic value) {
  if (value is! Map) throw const ApiResponseFormatException();
  try {
    return Map<String, dynamic>.from(value);
  } on TypeError {
    throw const ApiResponseFormatException();
  }
}

Map<String, dynamic> decodeApiMap(String responseBody) =>
    asApiMap(decodeApiJson(responseBody));

List<Map<String, dynamic>> decodeApiList(
  dynamic decoded, {
  bool allowWrappedResults = false,
}) {
  final data = allowWrappedResults && decoded is Map
      ? decoded['results']
      : decoded;
  if (data is! List) throw const ApiResponseFormatException();
  return data.map(asApiMap).toList();
}

List<Map<String, dynamic>> decodeApiListBody(
  String responseBody, {
  bool allowWrappedResults = false,
}) {
  final decoded = decodeApiJson(responseBody);
  return decodeApiList(decoded, allowWrappedResults: allowWrappedResults);
}

String safeApiErrorMessage(
  int statusCode,
  String responseBody, {
  required String fallback,
}) {
  if (statusCode >= 500) {
    return 'The server could not complete this action. Please try again.';
  }
  String? detail;
  try {
    final decoded = jsonDecode(responseBody);
    if (decoded is Map) {
      for (final value in [
        decoded['detail'],
        decoded['rating'],
        decoded['non_field_errors'],
      ]) {
        if (value is String && value.trim().isNotEmpty) {
          detail = value.trim();
          break;
        }
        if (value is List && value.isNotEmpty && value.first is String) {
          detail = (value.first as String).trim();
          break;
        }
      }
    }
  } on FormatException {
    // HTML and other non-API error bodies are intentionally not surfaced.
  }

  if (detail != null && detail.length <= 240) return detail;
  if (statusCode == 401 || statusCode == 403) {
    return 'You do not have permission to perform this action.';
  }
  if (statusCode == 404) return 'The report is no longer available.';
  return fallback;
}

int? apiInt(dynamic value) {
  if (value is int) return value;
  if (value is String) return int.tryParse(value.trim());
  return null;
}

int requiredApiInt(dynamic value) {
  final parsed = apiInt(value);
  if (parsed == null) throw const ApiResponseFormatException();
  return parsed;
}
