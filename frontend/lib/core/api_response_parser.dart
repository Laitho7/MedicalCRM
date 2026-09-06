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
