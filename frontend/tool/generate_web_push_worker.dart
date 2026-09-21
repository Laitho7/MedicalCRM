import 'dart:io';

const _requiredEnvironment = <String>[
  'FIREBASE_WEB_API_KEY',
  'FIREBASE_WEB_APP_ID',
  'FIREBASE_WEB_MESSAGING_SENDER_ID',
  'FIREBASE_WEB_PROJECT_ID',
  'FIREBASE_WEB_AUTH_DOMAIN',
  'FIREBASE_WEB_STORAGE_BUCKET',
];

void main(List<String> args) {
  final outputPath = args.isEmpty
      ? 'build/web/firebase-messaging-sw.js'
      : args.single;
  final missing = _requiredEnvironment
      .where((name) => (Platform.environment[name] ?? '').isEmpty)
      .toList();
  if (missing.isNotEmpty) {
    stderr.writeln(
      'Missing public Firebase web configuration: ${missing.join(', ')}',
    );
    exitCode = 64;
    return;
  }

  final sdkVersion = Platform.environment['FIREBASE_WEB_SDK_VERSION'];
  if (sdkVersion == null || sdkVersion.isEmpty) {
    stderr.writeln('FIREBASE_WEB_SDK_VERSION is required.');
    exitCode = 64;
    return;
  }

  var template = File(
    'web/firebase-messaging-sw.js.template',
  ).readAsStringSync();
  final replacements = <String, String>{
    '__FIREBASE_WEB_SDK_VERSION__': sdkVersion,
    for (final name in _requiredEnvironment)
      '__${name}__': Platform.environment[name]!,
    '__FIREBASE_WEB_MEASUREMENT_ID__':
        Platform.environment['FIREBASE_WEB_MEASUREMENT_ID'] ?? '',
  };
  replacements.forEach((placeholder, value) {
    template = template.replaceAll(placeholder, _jsString(value));
  });

  final output = File(outputPath);
  output.parent.createSync(recursive: true);
  output.writeAsStringSync(template);
  stdout.writeln('Wrote ${output.path}');
}

String _jsString(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll("'", r"\'")
    .replaceAll('\r', r'\r')
    .replaceAll('\n', r'\n');
