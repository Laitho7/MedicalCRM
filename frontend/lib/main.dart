import 'dart:async';
import 'dart:convert';

import 'features/activity_summary/activity_summary_help.dart';
import 'core/api_client.dart';
import 'features/product_questions/answer_dialog.dart';
import 'core/api_response_parser.dart';
import 'core/auth_storage.dart';
import 'core/reference_data_cache.dart';
import 'core/paged_response.dart';
import 'core/report_state_merge.dart';
import 'core/report_request_gate.dart';
import 'core/search_normalization.dart';
import 'features/report_history/report_history_models.dart';
import 'features/report_history/report_history_page.dart';
import 'features/gift_history/gift_history_models.dart';
import 'features/gift_history/gift_history_page.dart';
import 'features/customer_import/customer_import_page.dart';
import 'features/push_notifications/push_notification_service.dart';
import 'features/push_notifications/notification_tap_navigation.dart';
import 'features/report_evaluation/report_evaluation_panel.dart';
import 'features/celebrations/report_celebration.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:http/http.dart' as http;

part 'features/activity_summary/activity_summary_page.dart';

const kAppTitle = 'PHI+ CRM';
const kCompanyName = 'PHI PLUS Cosmetic Industry';
const kBrandCharcoal = Color(0xFF231F20);
const kBrandSilver = Color(0xFFA7A9AC);
const kCustomerPhoneMaxLength = 50;

ThemeData buildPhiTheme() {
  const colorScheme = ColorScheme(
    brightness: Brightness.light,
    primary: kBrandCharcoal,
    onPrimary: Colors.white,
    secondary: kBrandSilver,
    onSecondary: kBrandCharcoal,
    primaryContainer: Color(0xFFE5E5E5),
    onPrimaryContainer: kBrandCharcoal,
    secondaryContainer: Color(0xFFE5E5E5),
    onSecondaryContainer: kBrandCharcoal,
    tertiary: Color(0xFF606060),
    onTertiary: Colors.white,
    tertiaryContainer: Color(0xFFE5E5E5),
    onTertiaryContainer: kBrandCharcoal,
    error: Color(0xFFB3261E),
    onError: Colors.white,
    errorContainer: Color(0xFFF9DEDC),
    onErrorContainer: Color(0xFF410E0B),
    surface: Colors.white,
    onSurface: kBrandCharcoal,
    onSurfaceVariant: Color(0xFF505050),
    surfaceDim: Color(0xFFDADADA),
    surfaceBright: Colors.white,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Color(0xFFFAFAFA),
    surfaceContainer: Color(0xFFF4F4F4),
    surfaceContainerHigh: Color(0xFFEEEEEE),
    surfaceContainerHighest: Color(0xFFE5E5E5),
    surfaceTint: Colors.transparent,
    outline: Color(0xFF777777),
    outlineVariant: Color(0xFFCCCCCC),
    inverseSurface: kBrandCharcoal,
    onInverseSurface: Colors.white,
    inversePrimary: kBrandSilver,
    shadow: Colors.black,
    scrim: Colors.black,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: const Color(0xFFF4F4F4),
    appBarTheme: const AppBarTheme(
      backgroundColor: kBrandCharcoal,
      foregroundColor: Colors.white,
    ),
    chipTheme: const ChipThemeData(
      selectedColor: kBrandSilver,
      checkmarkColor: kBrandCharcoal,
      labelStyle: TextStyle(color: kBrandCharcoal),
    ),
  );
}

class AppSession {
  static String? token;
  static Map<String, dynamic>? user;

  static void clear() {
    areaReferenceDataCache.invalidate();
    reportCelebrationService.endSession();
    notificationTapNavigation.clearSession();
    token = null;
    user = null;
    unawaited(pushNotificationService.initializeTapHandling());
  }
}

class DoctorProfilePage extends StatefulWidget {
  final int profileId;
  final String profileName;
  const DoctorProfilePage({
    super.key,
    required this.profileId,
    required this.profileName,
  });
  @override
  State<DoctorProfilePage> createState() => _DoctorProfilePageState();
}

class _DoctorProfilePageState extends State<DoctorProfilePage> {
  late Future<Map<String, dynamic>> _profile;
  static const _relationTypes = <String, String>{
    'parent': 'Parent',
    'child': 'Child',
    'spouse': 'Spouse',
    'sibling': 'Sibling',
    'colleague_partner': 'Colleague/Partner',
    'professional_referral': 'Professional Referral',
    'other': 'Other',
  };
  bool get _canEditRelationships =>
      AppSession.user?['role']?.toString() == 'general_manager';
  String _inverseRelation(String relation) => relation == 'parent'
      ? 'child'
      : relation == 'child'
      ? 'parent'
      : relation;
  @override
  void initState() {
    super.initState();
    _profile = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final response = await apiClient.get(
      '/doctor-profiles/${widget.profileId}/',
    );
    if (response.statusCode != 200)
      throw Exception('Unable to load shared profile');
    return _decodeApiMap(response.body);
  }

  Future<void> _removeRelationship(int id) async {
    final response = await apiClient.delete(
      '/doctor-profile-relationships/$id/',
    );
    if (response.statusCode == 204 || response.statusCode == 200)
      setState(() {
        _profile = _load();
      });
    else if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'You do not have permission to remove this relationship.',
          ),
        ),
      );
  }

  Future<void> _editRelationship({Map<String, dynamic>? relationship}) async {
    final allResponse = await apiClient.get('/doctor-profiles/?page_size=100');
    if (allResponse.statusCode != 200 || !mounted) return;
    final profiles = _decodeApiList(
      _decodeApiJson(allResponse.body),
      allowWrappedResults: true,
    ).where((p) => _asInt(p['id']) != widget.profileId).toList();
    final editing = relationship != null;
    int? relatedId = editing ? _asInt(relationship['related_profile']) : null;
    String relation = editing
        ? relationship['relation_type']?.toString() ?? 'colleague_partner'
        : 'colleague_partner';
    final note = TextEditingController(
      text: editing ? relationship['note']?.toString() ?? '' : '',
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            editing ? 'Edit doctor relationship' : 'Add doctor relationship',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
        DropdownButtonFormField<int>(
                  decoration: const InputDecoration(
                    labelText: 'Related doctor',
                    border: OutlineInputBorder(),
                  ),
                  items: profiles
                      .map(
                        (p) => DropdownMenuItem<int>(
                          value: _asInt(p['id']),
                          child: Text(p['name']?.toString() ?? '-'),
                        ),
                      )
                      .toList(),
          initialValue: relatedId,
                  onChanged: editing
                      ? null
                      : (v) => setDialogState(() => relatedId = v),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: relation,
                  decoration: const InputDecoration(
                    labelText: 'Relationship',
                    border: OutlineInputBorder(),
                  ),
                  items: _relationTypes.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value),
                        ),
                      )
                      .toList(),
                  onChanged: (v) =>
                      setDialogState(() => relation = v ?? relation),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: note,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
        ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: relatedId == null
                  ? null
                  : () async {
        final payload = <String, dynamic>{
                        'relation_type':
                            editing && relationship['inverse'] == true
                            ? _inverseRelation(relation)
                            : relation,
          'note': note.text.trim(),
                        if (!editing) ...{
                          'profile': widget.profileId,
                          'related_profile': relatedId,
                        },
        };
        final response = editing
                          ? await apiClient.patch(
                              '/doctor-profile-relationships/${relationship['id']}/',
                              body: payload,
                            )
                          : await apiClient.post(
                              '/doctor-profile-relationships/',
                              body: payload,
                            );
        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      if (response.statusCode == (editing ? 200 : 201))
                        setState(() {
                          _profile = _load();
                        });
                      else if (mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'You do not have permission to save this relationship.',
                            ),
                          ),
                        );
                    },
              child: Text(editing ? 'Save' : 'Add'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.profileName)),
    body: FutureBuilder<Map<String, dynamic>>(
      future: _profile,
      builder: (context, snapshot) {
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
      final p = snapshot.data!;
        final locations =
            (p['locations'] as List?)?.map((v) => _asApiMap(v)).toList() ??
            const <Map<String, dynamic>>[];
        final relationships =
            (p['relationships'] as List?)?.map((v) => _asApiMap(v)).toList() ??
            const <Map<String, dynamic>>[];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _InfoCard(
              title: 'Shared doctor information',
              children: [
                _InfoRow(label: 'Name', value: _entityValue(p['name'])),
                _InfoRow(
                  label: 'Specialty',
                  value: _entityValue(p['specialty']),
                ),
                _InfoRow(label: 'Phone', value: _entityValue(p['phone'])),
                _InfoRow(
                  label: 'General notes',
                  value: _entityValue(p['notes']),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _InfoCard(
              title: 'Locations',
              children: locations.isEmpty
                  ? [const Text('No locations are visible in your scope.')]
                  : locations.map((location) {
                      final clinicHours = _optionalStoredText(
                        location['clinic_hours'],
                      );
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_entityValue(location['name'])),
                        subtitle: Text(
                          [
              '${_entityValue(location['representative_name'])} • ${_entityValue(location['area_name'])}',
                            if (clinicHours != null)
                              'Clinic hours: $clinicHours',
                          ].join('\n'),
                        ),
                        onTap: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DoctorDetailsPage(
                              doctorId: _asInt(location['id']),
                              doctorName:
                                  location['name']?.toString() ??
                                  widget.profileName,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
            ),
            const SizedBox(height: 12),
            _InfoCard(
              title: 'Relationships',
              children: [
                ...relationships.map(
                  (r) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${_entityValue(r['related_profile_name'])} (${_entityValue(r['relation_type'])})',
                    ),
                    subtitle: Text(_entityValue(r['note'])),
                    trailing: _canEditRelationships
                        ? Wrap(
                            children: [
                              IconButton(
                                key: const Key('profile-relationship-edit'),
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () =>
                                    _editRelationship(relationship: r),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _removeRelationship(
                                  _requiredApiInt(r['id']),
                                ),
                              ),
                            ],
                          )
                        : null,
                  ),
                ),
                if (_canEditRelationships)
                  OutlinedButton.icon(
                    onPressed: () => _editRelationship(),
                    icon: const Icon(Icons.add),
                    label: const Text('Add relationship'),
                  ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/* class ProductManagerHomePage extends StatefulWidget {
  final String signedInName;
  const ProductManagerHomePage({super.key, required this.signedInName});
  @override
  State<ProductManagerHomePage> createState() => _ProductManagerHomePageState();
}

class _ProductManagerHomePageState extends State<ProductManagerHomePage> {
  late Future<List<Map<String, dynamic>>> _questions;
  @override
  void initState() { super.initState(); _questions = _load(); }
  Future<List<Map<String, dynamic>>> _load() async {
    final response = await apiClient.get('/product-questions/');
    if (response.statusCode != 200) throw Exception('Unable to load questions');
    return _decodeApiList(_decodeApiJson(response.body), allowWrappedResults: true);
  }
  Future<void> _answer(Map<String, dynamic> question) async {
    final answer = TextEditingController(text: question['answer_text']?.toString() ?? '');
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(title: const Text('Answer Product Manager question'), content: TextField(controller: answer, minLines: 4, maxLines: 8, decoration: const InputDecoration(border: OutlineInputBorder())), actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')), FilledButton(onPressed: () async { final response = await apiClient.patch('/product-questions/${question['id']}/', body: {'answer_text': answer.text.trim()}); if (dialogContext.mounted) Navigator.pop(dialogContext); if (response.statusCode == 200) setState(() => _questions = _load()); }, child: const Text('Save answer'))]));
    answer.dispose();
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text('Product Questions • ${widget.signedInName}'), actions: [NotificationButton(role: 'product_manager', signedInName: widget.signedInName)]), body: FutureBuilder<List<Map<String, dynamic>>>(future: _questions, builder: (context, snapshot) { if (!snapshot.hasData) return const Center(child: CircularProgressIndicator()); final questions = snapshot.data!; return ListView.builder(padding: const EdgeInsets.all(16), itemCount: questions.length, itemBuilder: (context, index) { final q = questions[index]; final report = _asApiMap(q['report_details']); return Card(child: ListTile(title: Text(q['question_text']?.toString() ?? '-'), subtitle: Text('${q['status']} • Report #${q['report'] ?? '-'}\nCustomer: ${report['customer_name'] ?? '-'}\n${q['answer_text'] ?? ''}'), trailing: q['status'] == 'answered' ? const Icon(Icons.check_circle_outline) : IconButton(icon: const Icon(Icons.reply_outlined), onPressed: () => _answer(q))); }); }));
}

} */

class ProductManagerHomePage extends StatefulWidget {
  final String signedInName;
  const ProductManagerHomePage({super.key, required this.signedInName});
  @override
  State<ProductManagerHomePage> createState() => _ProductManagerHomePageState();
}

class _ProductManagerHomePageState extends State<ProductManagerHomePage> {
  late Future<List<Map<String, dynamic>>> _questions;
  @override
  void initState() {
    super.initState();
    _questions = _load();
  }

  bool _loggingOut = false;

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await confirmLogout(context);
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final sessionRevision = appSessionController.revision.value;
    final sessionToken = apiClient.token;
    final response = await apiClient.get('/product-questions/');
    if (!mounted ||
        sessionRevision != appSessionController.revision.value ||
        sessionToken != apiClient.token) {
      return const [];
    }
    if (response.statusCode != 200) throw Exception('Unable to load questions');
    return _decodeApiList(
      _decodeApiJson(response.body),
      allowWrappedResults: true,
    );
  }

  Future<void> _answer(Map<String, dynamic> question) async {
    final sessionRevision = appSessionController.revision.value;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AnswerDialog(
        question: question,
        save: (answer, version) async => (await apiClient.patch(
          '/product-questions/${question['id']}/',
          body: {'answer_text': answer, 'answer_version': version},
        )).statusCode,
      ),
    );
    if (saved == true && mounted &&
        sessionRevision == appSessionController.revision.value) {
      setState(() { _questions = _load(); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Product Questions - ${widget.signedInName}'),
      actions: [
        IconButton(tooltip: 'Refresh questions', onPressed: () => setState(() { _questions = _load(); }), icon: const Icon(Icons.refresh)),
        NotificationButton(
          role: 'product_manager',
          signedInName: widget.signedInName,
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: OutlinedButton.icon(
          onPressed: _loggingOut ? null : _logout,
          icon: const Icon(Icons.logout),
          label: Text(_loggingOut ? 'Signing out…' : 'Logout'),
        ),
      ),
    ),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: _questions,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('Unable to load questions. Use Refresh to retry.'));
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final questions = snapshot.data!;
        if (questions.isEmpty) {
          return const Center(child: Text('No assigned questions.'));
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: questions.length,
          itemBuilder: (context, index) {
            final q = questions[index];
            final report = _asApiMap(q['report_details']);
            final status = q['status']?.toString() ?? 'open';
            return Card(
              child: ListTile(
                title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(q['asking_representative_name']?.toString() ?? 'Unknown representative', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
                  Text(q['question_text']?.toString() ?? '-'),
                ]),
                subtitle: Text(
                  '$status - Report #${q['report'] ?? '-'}\nCustomer: ${report['customer_name'] ?? '-'}\n${q['answer_text'] ?? ''}${q['answer_edited_at'] != null ? '\nEdited' : ''}',
                ),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ProductQuestionReportPage(report: report, question: q),
                  ),
                ),
                trailing: IconButton(
                        tooltip: status == 'answered' ? 'Edit answer' : 'Answer question',
                        icon: Icon(status == 'answered' ? Icons.edit_outlined : Icons.reply_outlined),
                        onPressed: () => _answer(q),
                      ),
              ),
            );
          },
        );
      },
    ),
  );
}

class ProductQuestionReportPage extends StatelessWidget {
  final Map<String, dynamic> report;
  final Map<String, dynamic>? question;
  const ProductQuestionReportPage({super.key, required this.report, this.question});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Linked report (read-only)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (question != null) _InfoCard(title: question!['asking_representative_name']?.toString() ?? 'Unknown representative', children: [
            Text(question!['question_text']?.toString() ?? ''),
            Text(question!['answer_text']?.toString() ?? 'Awaiting answer'),
            if (question!['answer_edited_at'] != null) const Text('Edited'),
          ]),
          _InfoCard(
            title: 'Customer context',
            children: [
              _InfoRow(
                label: 'Customer',
                value: _entityValue(report['customer_name']),
              ),
              _InfoRow(
                label: 'Type',
                value: _entityValue(report['customer_type']),
              ),
              _InfoRow(
                label: 'Area',
                value: _entityValue(report['customer_area_name']),
              ),
              _InfoRow(
                label: 'Representative',
                value: _entityValue(report['representative_name']),
              ),
              _InfoRow(
                label: 'Visit date',
                value: _entityValue(report['visit_date']),
              ),
            ],
          ),
        const SizedBox(height: 12),
          _InfoCard(
            title: 'Full report',
            children: [Text(_entityValue(report['report']))],
          ),
        ],
      ),
    );
  }
}

class AppSessionController {
  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  Future<void>? _invalidation;

  Future<void> invalidate({bool pushAlreadyEnded = false}) {
    final inProgress = _invalidation;
    if (inProgress != null) return inProgress;
    if (apiClient.token == null && AppSession.token == null) {
      return Future<void>.value();
    }

    final operation = _invalidate(pushAlreadyEnded: pushAlreadyEnded);
    _invalidation = operation;
    return operation.whenComplete(() {
      _invalidation = null;
    });
  }

  Future<void> _invalidate({required bool pushAlreadyEnded}) async {
    try {
      if (!pushAlreadyEnded) {
        await pushNotificationService.endAuthenticatedSession();
      }
    } catch (_) {
      // Push failure must not prevent local auth clearing or login navigation.
    }
    try {
      await AuthStorage.deleteToken();
    } catch (_) {
      // Memory state must still be cleared if secure storage is unavailable.
    }
    apiClient.clearToken();
    AppSession.clear();
    notificationTapNavigation.resetNavigator();
    revision.value++;
  }
}

final appSessionController = AppSessionController();

final notificationTapNavigation = NotificationTapNavigation(
  isSessionCurrent: (session) =>
      AppSession.token == session && apiClient.token == session,
  pageBuilder: (_) {
    final user = AppSession.user;
    if (user == null) return const LoginPage();
    return NotificationCenterPage(
      role: user['role'].toString(),
      signedInName: (user['full_name'] ?? user['username'] ?? '').toString(),
    );
  },
);

final reportCelebrationService = ReportCelebrationService(
  apiClient: apiClient,
  navigatorKeyProvider: () => notificationTapNavigation.navigatorKey,
  onViewReport: _openCelebrationReport,
);

PushNotificationService pushNotificationService = PushNotificationService(
  apiClient: apiClient,
  onForegroundMessage: kIsWeb
      ? notificationTapNavigation.notificationOpened
      : null,
  onNotificationOpened: notificationTapNavigation.notificationOpened,
  onSessionEnded: notificationTapNavigation.clearSession,
);

void _authenticatedNavigationReady() {
  final token = AppSession.token;
  if (token != null) {
    notificationTapNavigation.authenticated(token);
    reportCelebrationService.startSession(
      token,
      AppSession.user?['role']?.toString() ?? 'unknown',
    );
  }
}

Widget? authenticatedHomeForRole({
  required String role,
  required String signedInName,
}) {
  if (role == 'representative') {
    return DoctorListPage(representativeName: signedInName);
  }
  if (role == 'product_manager') {
    return ProductManagerHomePage(signedInName: signedInName);
  }
  if (role == 'manager' ||
      role == 'general_manager' ||
      role == 'report_monitor') {
    return AdminDashboardPage(role: role, signedInName: signedInName);
  }
  return null;
}

dynamic _decodeApiJson(String responseBody) {
  return decodeApiJson(responseBody);
}

Map<String, dynamic> _asApiMap(dynamic value) {
  return asApiMap(value);
}

Map<String, dynamic> _decodeApiMap(String responseBody) =>
    decodeApiMap(responseBody);

List<Map<String, dynamic>> _decodeApiList(
  dynamic decoded, {
  bool allowWrappedResults = false,
}) {
  return decodeApiList(decoded, allowWrappedResults: allowWrappedResults);
}

List<Map<String, dynamic>> _decodeApiListBody(
  String responseBody, {
  bool allowWrappedResults = false,
}) {
  return decodeApiListBody(
    responseBody,
    allowWrappedResults: allowWrappedResults,
  );
}

int? _asInt(dynamic value) {
  return apiInt(value);
}

const operationalStatusValues = <String>[
  'ACTIVE',
  'CLOSED',
  'INACTIVE_TRAVELLED',
  'AWAITING_NEW_LOCATION',
  'DECEASED',
];

String operationalStatusLabel(dynamic value) {
  switch (value) {
    case 'CLOSED':
      return 'Closed';
    case 'INACTIVE_TRAVELLED':
      return 'Inactive – travelled';
    case 'AWAITING_NEW_LOCATION':
      return 'Awaiting new location';
    case 'DECEASED':
      return 'Deceased';
    case 'ACTIVE':
      return 'Active';
    default:
      return value == null || value.toString().trim().isEmpty
          ? 'Not provided'
          : 'Unknown status (${value.toString()})';
  }
}

int parseReportsLast7DaysCount(Map<String, dynamic> data) {
  final value = data['reports_last_7_days_count'];
  if (value is num) return value.toInt();
  final parsed = int.tryParse('$value');
  if (parsed == null) throw const ApiResponseFormatException();
  return parsed;
}

int _requiredApiInt(dynamic value) {
  return requiredApiInt(value);
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool isLoading = true;
  String? errorMessage;
  Widget? destination;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    try {
      final token = await AuthStorage.readToken();

      if (token == null || token.isEmpty) {
        if (!mounted) return;

        setState(() {
          destination = const LoginPage();
          isLoading = false;
        });

        return;
      }

      apiClient.token = token;
      final response = await apiClient.get('/auth/me/');

      if (response.statusCode != 200) {
        await AuthStorage.deleteToken();
        apiClient.clearToken();
        AppSession.clear();

        if (!mounted) return;

        setState(() {
          destination = const LoginPage();
          isLoading = false;
        });

        return;
      }
      final data = _decodeApiMap(response.body);
      final user = _asApiMap(data['user']);

      AppSession.token = token;
      AppSession.user = user;

      final role = user['role']?.toString() ?? 'unknown';

      final name = user['full_name']?.toString().trim().isNotEmpty == true
          ? user['full_name'].toString()
          : user['username'].toString();

      final nextPage = authenticatedHomeForRole(role: role, signedInName: name);
      if (nextPage == null) {
        await AuthStorage.deleteToken();
        apiClient.clearToken();
        AppSession.clear();
      }

      if (role == 'representative' ||
          role == 'manager' ||
          role == 'general_manager' ||
          role == 'product_manager') {
        unawaited(pushNotificationService.startAuthenticatedSession());
      }

      if (!mounted) return;
      setState(() {
        destination = nextPage ?? const LoginPage();
        isLoading = false;
      });
      if (AppSession.user != null) _authenticatedNavigationReady();
    } catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = e is ApiNetworkException
            ? e.message
            : 'Could not restore the login session.';
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: kBrandSilver,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarColor: kBrandSilver,
          systemNavigationBarDividerColor: kBrandSilver,
          systemNavigationBarIconBrightness: Brightness.dark,
          systemStatusBarContrastEnforced: false,
          systemNavigationBarContrastEnforced: false,
        ),
        child: Scaffold(
          backgroundColor: kBrandSilver,
          body: SizedBox.expand(
            child: Image.asset(
              'assets/branding/splash_logo.png',
              fit: BoxFit.cover,
              alignment: Alignment.center,
            ),
          ),
        ),
      );
    }

    if (errorMessage != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(errorMessage!),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      isLoading = true;
                      errorMessage = null;
                    });

                    _restoreSession();
                  },
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return destination ?? const LoginPage();
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  apiClient.onUnauthorized = appSessionController.invalidate;
  WidgetsBinding.instance.addObserver(notificationTapNavigation);
  WidgetsBinding.instance.addObserver(reportCelebrationService);
  unawaited(pushNotificationService.initializeTapHandling());
  runApp(const MedicalCrmApp());
  FlutterNativeSplash.remove();
}

Future<void> confirmLogout(BuildContext context) async {
  final shouldLogout = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Sign out?'),
      content: const Text('Are you sure you want to sign out of this account?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Sign Out'),
        ),
      ],
    ),
  );

  if (shouldLogout != true) {
    return;
  }

  try {
    await pushNotificationService.endAuthenticatedSession();
  } catch (_) {
    // Push cleanup is best-effort; normal logout must always complete.
  }

  try {
    await apiClient.post('/auth/logout/');
  } catch (_) {
    // Continue with local logout even if the backend
    // cannot be reached.
  }

  await appSessionController.invalidate(pushAlreadyEnded: true);
}

class MedicalCrmApp extends StatelessWidget {
  const MedicalCrmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: appSessionController.revision,
      builder: (context, revision, child) => MaterialApp(
        key: ValueKey(revision),
        navigatorKey: notificationTapNavigation.navigatorKey,
        navigatorObservers: [notificationTapNavigation],
        title: kAppTitle,
        debugShowCheckedModeBanner: false,
        theme: buildPhiTheme(),
        home: const AuthGate(),
      ),
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();

  bool obscurePassword = true;
  bool isLoading = false;
  String? errorMessage;

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final username = usernameController.text.trim();
    final password = passwordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() {
        errorMessage = 'Username and password are required';
      });
      return;
    }

    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final response = await apiClient.post(
        '/auth/login/',
        body: {'username': username, 'password': password},
        includeAuth: false,
      );

      if (response.statusCode != 200) {
        if (!mounted) return;
        String message;
        try {
          final errorData = _decodeApiMap(response.body);
          final backendMessage = errorData['message']?.toString().trim() ?? '';
          message = backendMessage.isEmpty
              ? 'Login failed: ${response.statusCode}'
              : backendMessage;
        } on ApiResponseFormatException {
          message = ApiResponseFormatException.message;
        }
        setState(() {
          errorMessage = message;
        });
        return;
      }

      final data = _decodeApiMap(response.body);

      if (data['success'] != true) {
        if (!mounted) return;

        setState(() {
          errorMessage = data['message']?.toString() ?? 'Login failed';
        });

        return;
      }

      final tokenValue = data['token'];
      final userValue = data['user'];
      if (tokenValue is! String || tokenValue.isEmpty || userValue is! Map) {
        throw const ApiResponseFormatException();
      }
      final String token = tokenValue;

      apiClient.token = token;
      await AuthStorage.saveToken(token);
      final user = _asApiMap(userValue);

      AppSession.token = token;
      AppSession.user = user;

      final String role = user['role']?.toString() ?? 'unknown';

      final String name =
          user['full_name']?.toString().trim().isNotEmpty == true
          ? user['full_name'].toString()
          : user['username'].toString();

      if (!mounted) return;

      final nextPage = authenticatedHomeForRole(role: role, signedInName: name);
      if (nextPage != null) {
        if (role == 'representative' ||
            role == 'manager' ||
            role == 'general_manager' ||
            role == 'product_manager') {
          unawaited(pushNotificationService.startAuthenticatedSession());
        }
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => nextPage),
        );
        _authenticatedNavigationReady();
        return;
      }

      setState(() {
        errorMessage = 'This account does not have a valid CRM role.';
      });
    } on ApiResponseFormatException catch (exception) {
      if (!mounted) return;

      setState(() {
        errorMessage = exception.toString();
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = 'Could not connect to the backend server.';
      });
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: SizedBox(
              width: 420,
              child: Card(
                elevation: 4,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        'assets/branding/phi_logo.png',
                        height: 120,
                        semanticLabel: '$kCompanyName logo',
                      ),

                      const SizedBox(height: 16),

                      const Text(
                        kAppTitle,
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                        ),
                      ),

                      const SizedBox(height: 6),

                      const Text(
                        kCompanyName,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),

                      const SizedBox(height: 6),

                      Text(
                        'Sign in to continue',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),

                      const SizedBox(height: 24),

                      TextField(
                        controller: usernameController,
                        enabled: !isLoading,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                        ),
                      ),

                      const SizedBox(height: 16),

                      TextField(
                        controller: passwordController,
                        enabled: !isLoading,
                        obscureText: obscurePassword,
                        onSubmitted: (_) {
                          if (!isLoading) {
                            _login();
                          }
                        },
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            tooltip: obscurePassword
                                ? 'Show password'
                                : 'Hide password',
                            onPressed: isLoading
                                ? null
                                : () {
                                    setState(() {
                                      obscurePassword = !obscurePassword;
                                    });
                                  },
                            icon: Icon(
                              obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                          border: const OutlineInputBorder(),
                        ),
                      ),

                      if (errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          errorMessage!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],

                      const SizedBox(height: 20),

                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: isLoading ? null : _login,
                          child: isLoading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('Sign In'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class NotificationButton extends StatefulWidget {
  final String role;
  final String signedInName;

  const NotificationButton({
    super.key,
    required this.role,
    required this.signedInName,
  });

  @override
  State<NotificationButton> createState() => _NotificationButtonState();
}

class _NotificationButtonState extends State<NotificationButton> {
  int? unreadCount;

  @override
  void initState() {
    super.initState();
    _loadUnreadCount();
  }

  Future<void> _loadUnreadCount() async {
    try {
      final response = await apiClient.get('/notifications/unread-count/');
      if (response.statusCode != 200) throw Exception();
      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map || decoded['unread_count'] is! num) {
        throw const ApiResponseFormatException();
      }
      if (mounted) {
        setState(() => unreadCount = (decoded['unread_count'] as num).toInt());
      }
    } catch (_) {
      if (mounted) setState(() => unreadCount = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = unreadCount;
    final icon = const Icon(Icons.notifications_outlined);
    return IconButton(
      tooltip: 'Notifications',
      onPressed: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => NotificationCenterPage(
              role: widget.role,
              signedInName: widget.signedInName,
            ),
            settings: const RouteSettings(
              name: NotificationTapNavigation.routeName,
            ),
          ),
        );
        if (mounted) _loadUnreadCount();
      },
      icon: count != null && count > 0
          ? Badge(label: Text(count > 99 ? '99+' : '$count'), child: icon)
          : icon,
    );
  }
}

class NotificationCenterPage extends StatefulWidget {
  final String role;
  final String signedInName;

  const NotificationCenterPage({
    super.key,
    required this.role,
    required this.signedInName,
  });

  @override
  State<NotificationCenterPage> createState() => _NotificationCenterPageState();
}

class _NotificationCenterPageState extends State<NotificationCenterPage> {
  String selectedFilter = 'All';
  late Future<List<Map<String, dynamic>>> _notifications;
  int? unreadCount;
  bool isMarkingAllRead = false;

  static const Map<String, String?> _filterValues = {
    'All': null,
    'Unread': 'unread',
    'Gifts': 'gift',
    'Recurring Gifts': 'recurring_gift',
    'Birthdays': 'birthday',
    'Private Events': 'private_event',
    'Reports': 'report',
    'Leaves': 'leave',
    'Other': 'other',
  };

  @override
  void initState() {
    super.initState();
    _notifications = _loadNotifications();
    _loadUnreadCount();
  }

  Future<List<Map<String, dynamic>>> _loadNotifications() async {
    final filter = _filterValues[selectedFilter];
    final path = filter == null
        ? '/notifications/'
        : filter == 'unread'
        ? '/notifications/?is_read=false'
        : '/notifications/?type=$filter';
    final response = await apiClient.get(path);
    if (response.statusCode != 200) {
      throw Exception('Failed to load notifications: ${response.statusCode}');
    }
    return _decodeApiListBody(response.body);
  }

  Future<void> _loadUnreadCount() async {
    try {
      final response = await apiClient.get('/notifications/unread-count/');
      if (response.statusCode != 200) throw Exception();
      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map || decoded['unread_count'] is! num) {
        throw const ApiResponseFormatException();
      }
      if (mounted) {
        setState(() => unreadCount = (decoded['unread_count'] as num).toInt());
      }
    } catch (_) {
      if (mounted) setState(() => unreadCount = null);
    }
  }

  Future<void> _refresh() async {
    final future = _loadNotifications();
    setState(() => _notifications = future);
    await Future.wait<void>([future.then<void>((_) {}), _loadUnreadCount()]);
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'gift':
        return Icons.card_giftcard_outlined;
      case 'recurring_gift':
        return Icons.autorenew;
      case 'birthday':
        return Icons.cake_outlined;
      case 'private_event':
        return Icons.event_note_outlined;
      case 'report':
        return Icons.description_outlined;
      case 'leave':
        return Icons.beach_access_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  String _formatCreatedAt(dynamic value) {
    final raw = value?.toString() ?? '';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final local = parsed.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }

  Future<void> _markAllAsRead() async {
    if (isMarkingAllRead || unreadCount == 0) return;
    setState(() => isMarkingAllRead = true);
    try {
      final response = await apiClient.patch('/notifications/mark-all-read/');
      if (response.statusCode != 200) throw Exception();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not mark notifications as read.')),
      );
      setState(() => isMarkingAllRead = false);
      return;
    }

    if (!mounted) return;
    try {
      await _refresh();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Notifications were marked as read, but could not be refreshed.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => isMarkingAllRead = false);
    }
  }

  Future<void> _openNotification(Map<String, dynamic> notification) async {
    if (notification['is_read'] != true) {
      final id = notification['id'];
      if (id is! int) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This notification cannot be opened.')),
        );
        return;
      }
      late String responseBody;
      try {
        final response = await apiClient.patch('/notifications/$id/read/');
        if (response.statusCode != 200) throw Exception();
        responseBody = response.body;
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not mark notification as read.')),
        );
        return;
      }

      try {
        notification = _decodeApiMap(responseBody);
      } catch (_) {
        notification = {...notification, 'is_read': true};
      }
      if (!mounted) return;
      try {
        await _refresh();
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Notification was marked as read, but could not be refreshed.',
            ),
          ),
        );
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(notification['title']?.toString() ?? 'Notification'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(notification['message']?.toString() ?? ''),
            const SizedBox(height: 12),
            Text(
              'Type: ${notification['notification_type_display'] ?? 'Other'}',
            ),
            if (notification['event_date'] != null)
              Text('Event date: ${notification['event_date']}'),
            Text('Created: ${_formatCreatedAt(notification['created_at'])}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: unreadCount == null || unreadCount == 0
                ? null
                : _markAllAsRead,
            child: Text(isMarkingAllRead ? 'Marking...' : 'Mark all read'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Card(
              child: ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: Text(
                  unreadCount == null
                      ? 'Unread count unavailable'
                      : '$unreadCount unread notification${unreadCount == 1 ? '' : 's'}',
                ),
                subtitle: const Text('Notifications addressed to your account'),
              ),
            ),
          ),
          SizedBox(
            height: 54,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              scrollDirection: Axis.horizontal,
              itemCount: _filterValues.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final filter = _filterValues.keys.elementAt(index);
                return ChoiceChip(
                  label: Text(filter),
                  selected: selectedFilter == filter,
                  onSelected: (_) {
                    setState(() {
                      selectedFilter = filter;
                      _notifications = _loadNotifications();
                    });
                  },
                );
              },
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _notifications,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Could not load notifications.'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _refresh,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                }
                final items = snapshot.data ?? [];
                if (items.isEmpty) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.notifications_none, size: 54),
                        SizedBox(height: 12),
                        Text('No notifications in this category'),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final notification = items[index];
                      final isRead = notification['is_read'] == true;
                      final representativeName =
                          notification['representative_name']?.toString() ?? '';
                      final managerName =
                          notification['manager_name']?.toString() ?? '';
                      final contextName = representativeName.isNotEmpty
                          ? representativeName
                          : managerName;
                      return Card(
                        color: isRead
                            ? null
                            : Theme.of(context).colorScheme.primaryContainer
                                  .withValues(alpha: 0.35),
                        child: ListTile(
                          leading: CircleAvatar(
                            child: Icon(
                              _iconForType(
                                notification['notification_type']?.toString() ??
                                    'other',
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  notification['title']?.toString() ??
                                      'Notification',
                                  style: TextStyle(
                                    fontWeight: isRead
                                        ? FontWeight.normal
                                        : FontWeight.bold,
                                  ),
                                ),
                              ),
                              if (!isRead)
                                Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(notification['message']?.toString() ?? ''),
                                const SizedBox(height: 7),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 5,
                                  children: [
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        notification['notification_type_display']
                                                ?.toString() ??
                                            'Other',
                                      ),
                                    ),
                                    if (widget.role != 'representative' &&
                                        contextName.isNotEmpty)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        avatar: const Icon(
                                          Icons.badge_outlined,
                                          size: 17,
                                        ),
                                        label: Text(contextName),
                                      ),
                                  ],
                                ),
                                if (notification['event_date'] != null)
                                  Text(
                                    'Event date: ${notification['event_date']}',
                                  ),
                                Text(
                                  _formatCreatedAt(notification['created_at']),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          onTap: () => _openNotification(notification),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class DoctorListPage extends StatefulWidget {
  final String representativeName;

  const DoctorListPage({super.key, this.representativeName = 'Representative'});

  @override
  State<DoctorListPage> createState() => _DoctorListPageState();
}

class _DoctorListPageState extends State<DoctorListPage> {
  static const _pageSize = 25;
  String searchText = '';
  int selectedTab = 0;

  List<Map<String, dynamic>> apiDoctors = [];
  bool isLoadingDoctors = true;
  String? doctorsError;

  List<Map<String, dynamic>> apiPharmacies = [];
  bool isLoadingPharmacies = true;
  String? pharmaciesError;
  int? reportsLast7DaysCount;
  bool isLoadingReportsLast7Days = true;
  bool loadingMoreDoctors = false;
  bool loadingMorePharmacies = false;
  bool hasMoreDoctors = true;
  bool hasMorePharmacies = true;
  int doctorsPage = 1;
  int pharmaciesPage = 1;
  int _doctorsRequestGeneration = 0;
  int _pharmaciesRequestGeneration = 0;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _loadDoctors();
    _loadPharmacies();
    _loadReportsLast7DaysCount();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadReportsLast7DaysCount() async {
    if (mounted) setState(() => isLoadingReportsLast7Days = true);
    try {
      final response = await apiClient.get('/dashboard/');
      if (response.statusCode != 200) throw Exception();
      final data = _decodeApiJson(response.body);
      if (data is! Map) {
        throw const ApiResponseFormatException();
      }
      if (!mounted) return;
      setState(() {
        reportsLast7DaysCount = parseReportsLast7DaysCount(_asApiMap(data));
        isLoadingReportsLast7Days = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        reportsLast7DaysCount = null;
        isLoadingReportsLast7Days = false;
      });
    }
  }

  Future<void> _loadDoctors({bool reset = true}) async {
    final token = AppSession.token;

    if (token == null) {
      setState(() {
        isLoadingDoctors = false;
        doctorsError = 'No login token found.';
      });
      return;
    }

    final generation = reset
        ? ++_doctorsRequestGeneration
        : _doctorsRequestGeneration;
    if (reset) {
      doctorsPage = 1;
      hasMoreDoctors = true;
      if (mounted) setState(() => isLoadingDoctors = true);
    } else {
      if (loadingMoreDoctors || !hasMoreDoctors) return;
      if (mounted) setState(() => loadingMoreDoctors = true);
    }
    try {
      apiClient.token = token;

      final search = searchText.trim();
      final response = await apiClient.get(
        '/doctors/?page=$doctorsPage&page_size=$_pageSize'
        '${search.isEmpty ? '' : '&search=${Uri.encodeQueryComponent(search)}'}',
      );

      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          isLoadingDoctors = false;
          doctorsError = 'Failed to load doctors: ${response.statusCode}';
        });
        return;
      }

      final page = decodeApiPage(response.body);
      if (generation != _doctorsRequestGeneration) return;

      setState(() {
        apiDoctors = reset
            ? page.items
            : appendUniqueById(apiDoctors, page.items);
        hasMoreDoctors = page.hasMore;
        if (page.hasMore) doctorsPage += 1;
        isLoadingDoctors = false;
        loadingMoreDoctors = false;
        doctorsError = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoadingDoctors = false;
        loadingMoreDoctors = false;
        doctorsError = 'Could not connect to backend.';
      });
    }
  }

  Future<void> _loadPharmacies({bool reset = true}) async {
    final token = AppSession.token;

    if (token == null) {
      setState(() {
        isLoadingPharmacies = false;
        pharmaciesError = 'No login token found.';
      });
      return;
    }

    final generation = reset
        ? ++_pharmaciesRequestGeneration
        : _pharmaciesRequestGeneration;
    if (reset) {
      pharmaciesPage = 1;
      hasMorePharmacies = true;
      if (mounted) setState(() => isLoadingPharmacies = true);
    } else {
      if (loadingMorePharmacies || !hasMorePharmacies) return;
      if (mounted) setState(() => loadingMorePharmacies = true);
    }
    try {
      apiClient.token = token;

      final search = searchText.trim();
      final response = await apiClient.get(
        '/pharmacies/?page=$pharmaciesPage&page_size=$_pageSize'
        '${search.isEmpty ? '' : '&search=${Uri.encodeQueryComponent(search)}'}',
      );

      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          isLoadingPharmacies = false;
          pharmaciesError = 'Failed to load pharmacies: ${response.statusCode}';
        });
        return;
      }

      final page = decodeApiPage(response.body);
      if (generation != _pharmaciesRequestGeneration) return;

      setState(() {
        apiPharmacies = reset
            ? page.items
            : appendUniqueById(apiPharmacies, page.items);
        hasMorePharmacies = page.hasMore;
        if (page.hasMore) pharmaciesPage += 1;
        isLoadingPharmacies = false;
        loadingMorePharmacies = false;
        pharmaciesError = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoadingPharmacies = false;
        loadingMorePharmacies = false;
        pharmaciesError = 'Could not connect to backend.';
      });
    }
  }

  Future<void> _loadMoreCurrentTab() {
    return selectedTab == 0
        ? _loadDoctors(reset: false)
        : _loadPharmacies(reset: false);
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> currentList = selectedTab == 0
        ? apiDoctors
        : apiPharmacies;
    final isLoadingCurrentTab = selectedTab == 0
        ? isLoadingDoctors
        : isLoadingPharmacies;
    final currentTabError = selectedTab == 0 ? doctorsError : pharmaciesError;

    final query = normalizeSmartSearch(searchText);

    final filteredList = currentList
        .where(
          (item) => smartSearchMatches([
            item['name'],
            item['area_name'],
            item['representative_name'],
            item['operational_status'],
            item['operational_status_note'],
          ], query),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('$kAppTitle • ${widget.representativeName}'),
        actions: [
          NotificationButton(
            role: 'representative',
            signedInName: widget.representativeName,
          ),
          IconButton(
            tooltip: 'My Reports',
            icon: const Icon(Icons.assignment_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MyReportsPage(
                  onOpenReport: (report) =>
                      openCompletedReport(context, report),
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Add customer',
            icon: const Icon(Icons.add),
            onSelected: (value) async {
              final saved = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => _AdminEntityFormPage(
                    entityType: value,
                    representativeOnly: true,
                  ),
                ),
              );
              if (saved == true && mounted) {
                await Future.wait([_loadDoctors(), _loadPharmacies()]);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'Doctor', child: Text('Add Doctor')),
              PopupMenuItem(value: 'Pharmacy', child: Text('Add Pharmacy')),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            onSelected: (value) {
              switch (value) {
                case 'drafts':
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DraftReportsPage()),
                  );
                  break;
                case 'leave':
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RepresentativeLeavePage(),
                    ),
                  );
                  break;
                case 'not_supportive':
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const NotSupportiveDoctorsPage(),
                    ),
                  );
                  break;
                case 'gifts':
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GiftRemindersPage(),
                    ),
                  );
                  break;
                case 'today_events':
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const EventSchedulePage(
                        title: 'Today Events',
                        endpoint: '/events/today/',
                        emptyMessage: 'No events today',
                      ),
                    ),
                  );
                  break;
                case 'upcoming_events':
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const EventSchedulePage(
                        title: 'Upcoming Events',
                        endpoint: '/events/upcoming/',
                        emptyMessage: 'No events in the next 30 days',
                      ),
                    ),
                  );
                  break;
                case 'logout':
                  confirmLogout(context);
                  break;
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'drafts',
                child: ListTile(
                  leading: Icon(Icons.drafts_outlined),
                  title: Text('Draft Reports'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'leave',
                child: ListTile(
                  leading: Icon(Icons.beach_access_outlined),
                  title: Text('Leave'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'not_supportive',
                child: ListTile(
                  leading: Icon(Icons.warning_amber_outlined),
                  title: Text('Not Supportive Doctors'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'gifts',
                child: ListTile(
                  leading: Icon(Icons.card_giftcard_outlined),
                  title: Text('Gift Reminders'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'today_events',
                child: ListTile(
                  leading: Icon(Icons.today_outlined),
                  title: Text('Today Events'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'upcoming_events',
                child: ListTile(
                  leading: Icon(Icons.upcoming_outlined),
                  title: Text('Upcoming Events'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  leading: Icon(Icons.logout),
                  title: Text('Sign Out'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (isLoadingCurrentTab && currentList.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              ),

            if (currentTabError != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  currentTabError,
                  style: const TextStyle(color: Colors.red),
                ),
              ),

            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Doctors')),
                ButtonSegment(value: 1, label: Text('Pharmacists')),
              ],
              selected: {selectedTab},
              onSelectionChanged: (value) {
                setState(() {
                  selectedTab = value.first;
                  searchText = '';
                });
                if (value.first == 0) {
                  _loadDoctors();
                } else {
                  _loadPharmacies();
                }
              },
            ),
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                leading: const Icon(Icons.today),
                title: const Text('Reports in the last 7 days'),
                subtitle: const Text('Your submitted reports, including today'),
                trailing: isLoadingReportsLast7Days
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        reportsLast7DaysCount?.toString() ?? '—',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                onTap: () async {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MyReportsPage(
                        onOpenReport: (report) =>
                            openCompletedReport(context, report),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              onChanged: (value) {
                setState(() => searchText = value);
                _searchDebounce?.cancel();
                _searchDebounce = Timer(const Duration(milliseconds: 250), () {
                  if (!mounted) return;
                  if (selectedTab == 0) {
                    _loadDoctors();
                  } else {
                    _loadPharmacies();
                  }
                });
              },
              decoration: InputDecoration(
                labelText: selectedTab == 0
                    ? 'Search doctor'
                    : 'Search pharmacist',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.metrics.extentAfter < 300) {
                    _loadMoreCurrentTab();
                  }
                  return false;
                },
                child: ListView.separated(
                  itemCount:
                      filteredList.length +
                      ((selectedTab == 0 ? hasMoreDoctors : hasMorePharmacies)
                          ? 1
                          : 0),
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (context, index) {
                    if (index >= filteredList.length) {
                      final loadingMore = selectedTab == 0
                          ? loadingMoreDoctors
                          : loadingMorePharmacies;
                      return Padding(
                        padding: const EdgeInsets.all(12),
                        child: Center(
                          child: loadingMore
                              ? const CircularProgressIndicator(strokeWidth: 2)
                              : TextButton(
                                  onPressed: _loadMoreCurrentTab,
                                  child: const Text('Load more'),
                                ),
                        ),
                      );
                    }
                    final item = filteredList[index];
                    final name = item['name']?.toString() ?? '';
                    final customerId = _asInt(item['id']);

                    return ListTile(
                      title: Text(name),
                      subtitle: Text(
                        '${operationalStatusLabel(item['operational_status'])} · ${item['area_name'] ?? ''}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => selectedTab == 0
                                ? DoctorDetailsPage(
                                    doctorId: customerId,
                                    doctorName: name,
                                  )
                                : PharmacistDetailsPage(
                                    pharmacyId: customerId,
                                    pharmacistName: name,
                                  ),
                          ),
                        );
                        _loadReportsLast7DaysCount();
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PharmacistDetailsPage extends StatefulWidget {
  final int? pharmacyId;
  final String pharmacistName;
  final ReportReadStateChanged? onReportReadStateChanged;

  const PharmacistDetailsPage({
    super.key,
    this.pharmacyId,
    required this.pharmacistName,
    this.onReportReadStateChanged,
  });

  @override
  State<PharmacistDetailsPage> createState() => _PharmacistDetailsPageState();
}

class _PharmacistDetailsPageState extends State<PharmacistDetailsPage> {
  late Future<Map<String, dynamic>> _pharmacyDetails;
  late Future<List<CompletedVisitReport>> _reports;
  late Future<List<GiftOccurrence>> _gifts;

  @override
  void initState() {
    super.initState();
    _pharmacyDetails = _loadPharmacyDetails();
    _reports = _loadReports(pharmacyId: widget.pharmacyId);
    _gifts = widget.pharmacyId == null
        ? Future.value(const [])
        : loadGiftOccurrences(
            apiClient,
            GiftHistoryTarget.pharmacy(
              id: widget.pharmacyId!,
              customerName: widget.pharmacistName,
            ),
          );
  }

  Future<Map<String, dynamic>> _loadPharmacyDetails() async {
    if (widget.pharmacyId == null) {
      throw Exception('Pharmacy ID is missing.');
    }

    final response = await apiClient.get('/pharmacies/${widget.pharmacyId}/');

    if (response.statusCode != 200) {
      throw Exception('Failed to load pharmacy: ${response.statusCode}');
    }

    return _decodeApiMap(response.body);
  }

  String _displayValue(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? '-' : text;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.pharmacistName)),
      body: SafeArea(
        child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FutureBuilder<Map<String, dynamic>>(
            future: _pharmacyDetails,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                );
              }

              if (snapshot.hasError || !snapshot.hasData) {
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Could not load pharmacy details.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                );
              }

              final pharmacy = snapshot.data!;

                final supportive = _supportStatusLabel(
                  pharmacy['is_supportive'],
                );

                final socialMedia =
                    pharmacy['interested_in_social_media'] == true
                  ? 'Yes'
                  : 'No';

              return _InfoCard(
                title: 'Pharmacy Info',
                children: [
                  _InfoRow(
                    label: 'Pharmacy name',
                    value: _displayValue(pharmacy['name']),
                  ),
                  _InfoRow(
                    label: 'Pharmacist name',
                    value: _displayValue(pharmacy['pharmacist_name']),
                  ),
                  _InfoRow(
                    label: 'Phone',
                    value: _displayValue(pharmacy['phone']),
                  ),
                  _InfoRow(
                    label: 'Rating',
                      value: ratingDisplayLabel(
                        _displayValue(pharmacy['rating']),
                      ),
                  ),
                  _InfoRow(
                    label: 'Operational status',
                      value: operationalStatusLabel(
                        pharmacy['operational_status'],
                      ),
                  ),
                    if (_optionalStoredText(
                          pharmacy['operational_status_note'],
                        ) !=
                        null)
                    _InfoRow(
                      label: 'Status note',
                      value: pharmacy['operational_status_note'].toString(),
                    ),
                  _InfoRow(
                    label: 'Area',
                    value: _displayValue(pharmacy['area_name']),
                  ),
                  _InfoRow(
                    label: 'Address',
                    value: _displayValue(pharmacy['address']),
                  ),
                  _InfoRow(
                    label: 'Representative',
                    value: _displayValue(pharmacy['representative_name']),
                  ),
                  _InfoRow(label: 'Supportive', value: supportive),
                    _InfoRow(
                      label: 'Social media interest',
                      value: socialMedia,
                    ),
                  _InfoRow(
                    label: 'Not supportive reason',
                    value: _displayValue(pharmacy['not_supportive_reason']),
                  ),
                  if ((pharmacy['related_doctors'] as List?)?.isNotEmpty ==
                      true) ...[
                    const Divider(),
                    const Text(
                      'Related doctors',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                      ...((pharmacy['related_doctors'] as List?) ?? const [])
                          .map((raw) {
                        final related = _asApiMap(raw);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(related['name']?.toString() ?? '-'),
                          subtitle: Text(
                            [
                              if (related['classification'] != null ||
                                  related['rating'] != null)
                                'Classification: ${ratingDisplayLabel(related['classification'] ?? related['rating'])}',
                              if (related['specialty'] != null &&
                                  related['specialty'].toString().trim().isNotEmpty)
                                'Specialty: ${related['specialty']}',
                              if (related['area_name'] != null)
                                'Area: ${related['area_name']}',
                            ].join('\n'),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DoctorDetailsPage(
                                doctorId: _asInt(related['id']),
                                    doctorName:
                                        related['name']?.toString() ?? '-',
                              ),
                            ),
                          ),
                        );
                          }),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.pharmacyId == null
                ? null
                : () async {
                    final saved = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => RepresentativeEntityEditPage(
                          entityType: 'Pharmacy',
                          pharmacyId: widget.pharmacyId,
                        ),
                      ),
                    );
                    if (saved == true && mounted) {
                      setState(() {
                        _pharmacyDetails = _loadPharmacyDetails();
                      });
                    }
                  },
            icon: const Icon(Icons.edit),
            label: const Text('Edit Pharmacist Info'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => CustomerEventsPage(
                    pharmacyId: widget.pharmacyId,
                    customerName: widget.pharmacistName,
                    customerType: 'Pharmacy',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.event_note_outlined),
            label: const Text('Birthdays & Private Events'),
          ),
          const SizedBox(height: 16),
          if (widget.pharmacyId != null)
            LatestReportsCard(
              title: 'Reports',
              reports: _reports,
              client: apiClient,
              target: ReportHistoryTarget.pharmacy(
                id: widget.pharmacyId!,
                customerName: widget.pharmacistName,
              ),
              onOpenReport: (report) => openCompletedReport(context, report),
              onReportsChanged: () {
                if (mounted) {
                  setState(() {
                    _reports = _loadReports(pharmacyId: widget.pharmacyId);
                  });
                }
              },
              onReportReadStateChanged: widget.onReportReadStateChanged,
              onViewAll: () async {
                await Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReportHistoryPage(
                      target: ReportHistoryTarget.pharmacy(
                        id: widget.pharmacyId!,
                        customerName: widget.pharmacistName,
                      ),
                          onOpenReport: (report) =>
                          openCompletedReport(context, report),
                          onReportReadStateChanged:
                              widget.onReportReadStateChanged,
                    ),
                  ),
                );
                if (mounted) {
                  setState(() {
                    _reports = _loadReports(pharmacyId: widget.pharmacyId);
                  });
                }
              },
            ),
          const SizedBox(height: 16),
          if (widget.pharmacyId != null)
            LatestGiftsCard(
              gifts: _gifts,
              target: GiftHistoryTarget.pharmacy(
                id: widget.pharmacyId!,
                customerName: widget.pharmacistName,
              ),
              onChanged: () {
                setState(() {
                  _gifts = loadGiftOccurrences(
                    apiClient,
                    GiftHistoryTarget.pharmacy(
                      id: widget.pharmacyId!,
                      customerName: widget.pharmacistName,
                    ),
                  );
                });
              },
              onViewAll: () async {
                await Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GiftHistoryPage(
                      target: GiftHistoryTarget.pharmacy(
                        id: widget.pharmacyId!,
                        customerName: widget.pharmacistName,
                      ),
                    ),
                  ),
                );
                if (mounted) {
                  setState(() {
                    _gifts = loadGiftOccurrences(
                      apiClient,
                      GiftHistoryTarget.pharmacy(
                        id: widget.pharmacyId!,
                        customerName: widget.pharmacistName,
                      ),
                    );
                  });
                }
              },
            ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: widget.pharmacyId == null
                ? null
                : () async {
                    final submitted = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AddVisitReportPage(
                          pharmacyId: widget.pharmacyId,
                          customerName: widget.pharmacistName,
                        ),
                      ),
                    );
                    if (submitted == true && mounted) {
                      setState(() {
                          _reports = _loadReports(
                            pharmacyId: widget.pharmacyId,
                          );
                      });
                    }
                  },
            icon: const Icon(Icons.add),
            label: const Text('Add Report'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.pharmacyId == null
                ? null
                : () async {
                    final added = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AddGiftPage(
                          pharmacyId: widget.pharmacyId,
                          customerName: widget.pharmacistName,
                        ),
                      ),
                    );
                    if (added == true && mounted) {
                      setState(() {
                        _gifts = loadGiftOccurrences(
                          apiClient,
                          GiftHistoryTarget.pharmacy(
                            id: widget.pharmacyId!,
                            customerName: widget.pharmacistName,
                          ),
                        );
                      });
                    }
                  },
            icon: const Icon(Icons.card_giftcard),
            label: const Text('Add Gift'),
          ),
        ],
      ),
      ),
    );
  }
}

class DoctorRelationshipsPanel extends StatefulWidget {
  final int doctorId;

  const DoctorRelationshipsPanel({super.key, required this.doctorId});

  @override
  State<DoctorRelationshipsPanel> createState() =>
      _DoctorRelationshipsPanelState();
}

class _DoctorRelationshipsPanelState extends State<DoctorRelationshipsPanel> {
  static const relationTypes = <String, String>{
    'parent': 'Parent',
    'child': 'Child',
    'spouse': 'Spouse',
    'sibling': 'Sibling',
    'colleague_partner': 'Colleague/Partner',
    'professional_referral': 'Professional Referral',
    'other': 'Other',
  };
  late Future<Map<String, dynamic>> relationships;
  bool get canEdit => AppSession.user?['role']?.toString() == 'general_manager';

  @override
  void initState() {
    super.initState();
    relationships = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final response = await apiClient.get(
      '/doctors/${widget.doctorId}/relationships/',
    );
    if (response.statusCode != 200)
      throw Exception('Could not load doctor relationships.');
    return _asApiMap(_decodeApiJson(response.body));
  }

  String inverseRelation(String relation) => relation == 'parent'
      ? 'child'
      : relation == 'child'
      ? 'parent'
      : relation;

  Future<void> _deleteRelationship(int id) async {
    final response = await apiClient.delete(
      '/doctor-profile-relationships/$id/',
    );
    if (response.statusCode == 204 || response.statusCode == 200)
      setState(() {
        relationships = _load();
      });
  }

  Future<void> _editRelationship({Map<String, dynamic>? existing}) async {
    final doctorsResponse = await apiClient.get('/doctors/?page_size=100');
    if (doctorsResponse.statusCode != 200 || !mounted) return;
    final doctors = _decodeApiList(
      _decodeApiJson(doctorsResponse.body),
      allowWrappedResults: true,
    ).where((doctor) => _asInt(doctor['id']) != widget.doctorId).toList();
    final editing = existing != null;
    int? relatedDoctorId = editing
        ? _asInt(existing['related_doctor_id'])
        : null;
    String relation =
        existing?['relation_type']?.toString() ?? 'colleague_partner';
    final note = TextEditingController(
      text: existing?['note']?.toString() ?? '',
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            editing ? 'Edit doctor relationship' : 'Add doctor relationship',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
            if (editing)
                  TextFormField(
                    initialValue:
                        existing['related_profile_name']?.toString() ?? '-',
                    readOnly: true,
                    decoration: const InputDecoration(
                      labelText: 'Related doctor',
                      border: OutlineInputBorder(),
                    ),
                  )
            else
              Autocomplete<Map<String, dynamic>>(
                    displayStringForOption: (doctor) =>
                        doctor['name']?.toString() ?? '',
                optionsBuilder: (value) {
                  final query = value.text.trim().toLowerCase();
                      return doctors.where(
                        (doctor) =>
                            query.isEmpty ||
                            (doctor['name']?.toString().toLowerCase().contains(
                                  query,
                                ) ??
                                false),
                      );
                },
                    onSelected: (doctor) => setDialogState(
                      () => relatedDoctorId = _asInt(doctor['id']),
                    ),
                    fieldViewBuilder:
                        (context, controller, focusNode, onSubmitted) =>
                            TextFormField(
                              key: const Key('doctor-relationship-search'),
                              controller: controller,
                              focusNode: focusNode,
                              decoration: const InputDecoration(
                                labelText: 'Search another doctor',
                                border: OutlineInputBorder(),
                              ),
                            ),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: relation,
                  decoration: const InputDecoration(
                    labelText: 'Relationship',
                    border: OutlineInputBorder(),
                  ),
                  items: relationTypes.entries
                      .map(
                        (entry) => DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => relation = value ?? relation),
              ),
            const SizedBox(height: 12),
                TextField(
                  controller: note,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: relatedDoctorId == null && !editing
                  ? null
                  : () async {
                final response = editing
                          ? await apiClient.patch(
                              '/doctor-profile-relationships/${existing['id']}/',
                              body: {
                                'relation_type': existing['inverse'] == true
                                    ? inverseRelation(relation)
                                    : relation,
                                'note': note.text.trim(),
                              },
                            )
                          : await apiClient.post(
                              '/doctors/${widget.doctorId}/relationships/',
                              body: {
                                'related_doctor': relatedDoctorId,
                                'relation_type': relation,
                                'note': note.text.trim(),
                              },
                            );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                      if ((editing && response.statusCode == 200) ||
                          (!editing && response.statusCode == 201))
                        setState(() {
                          relationships = _load();
                        });
                      else if (mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'You do not have permission to save this relationship.',
                            ),
                          ),
                        );
              },
              child: Text(editing ? 'Save' : 'Add'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: relationships,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting)
        return const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        );
      if (snapshot.hasError || !snapshot.hasData)
        return const _InfoCard(
          title: 'Doctor relationships',
          children: [Text('Could not load doctor relationships.')],
        );
      final rows =
          (snapshot.data!['relationships'] as List?)
              ?.map((raw) => _asApiMap(raw))
              .toList() ??
          const <Map<String, dynamic>>[];
      return _InfoCard(
        title: 'Doctor relationships',
        children: [
        if (rows.isEmpty) const Text('No relationships recorded.'),
          ...rows.map(
            (row) => ListTile(
          contentPadding: EdgeInsets.zero,
              title: Text(
                '${_entityValue(row['related_profile_name'])} (${relationTypes[row['relation_type']] ?? _entityValue(row['relation_type'])})',
              ),
          subtitle: Text(_entityValue(row['note'])),
              trailing: canEdit
                  ? Wrap(
                      children: [
                        IconButton(
                          key: const Key('doctor-relationship-edit'),
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _editRelationship(existing: row),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () =>
                              _deleteRelationship(_requiredApiInt(row['id'])),
                        ),
                      ],
                    )
                  : null,
            ),
          ),
          if (canEdit)
            OutlinedButton.icon(
              onPressed: () => _editRelationship(),
              icon: const Icon(Icons.add),
              label: const Text('Add relationship'),
            ),
        ],
      );
    },
  );
}

class DoctorDetailsPage extends StatefulWidget {
  final int? doctorId;
  final String doctorName;
  final ReportReadStateChanged? onReportReadStateChanged;

  const DoctorDetailsPage({
    super.key,
    this.doctorId,
    required this.doctorName,
    this.onReportReadStateChanged,
  });

  @override
  State<DoctorDetailsPage> createState() => _DoctorDetailsPageState();
}

class _DoctorDetailsPageState extends State<DoctorDetailsPage> {
  late Future<Map<String, dynamic>> _doctorDetails;
  late Future<List<CompletedVisitReport>> _reports;
  late Future<List<GiftOccurrence>> _gifts;
  int? _doctorProfileId;

  @override
  void initState() {
    super.initState();
    _doctorDetails = _loadDoctorDetails();
    _reports = _loadReports(doctorId: widget.doctorId);
    _gifts = widget.doctorId == null
        ? Future.value(const [])
        : loadGiftOccurrences(
            apiClient,
            GiftHistoryTarget.doctor(
              id: widget.doctorId!,
              customerName: widget.doctorName,
            ),
          );
  }

  Future<Map<String, dynamic>> _loadDoctorDetails() async {
    if (widget.doctorId == null) {
      throw Exception('Doctor ID is missing.');
    }

    final response = await apiClient.get('/doctors/${widget.doctorId}/');

    if (response.statusCode != 200) {
      throw Exception('Failed to load doctor: ${response.statusCode}');
    }

    final doctor = _decodeApiMap(response.body);
    _doctorProfileId = _asInt(doctor['doctor_profile']);
    return doctor;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.doctorName)),
      body: SafeArea(
        child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FutureBuilder<Map<String, dynamic>>(
            future: _doctorDetails,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                );
              }

              if (snapshot.hasError || !snapshot.hasData) {
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Could not load doctor details.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                );
              }

              final doctor = snapshot.data!;

              final supportive = _supportStatusLabel(doctor['is_supportive']);

              final socialMedia = doctor['interested_in_social_media'] == true
                  ? 'Yes'
                  : 'No';

              return _InfoCard(
                title: 'Doctor Info',
                children: [
                  _InfoRow(
                    label: 'Name',
                    value: doctor['name']?.toString() ?? '-',
                  ),
                  if (doctor['doctor_profile'] != null)
                    _InfoRow(
                      label: 'Shared doctor profile',
                      value: doctor['doctor_profile_name']?.toString() ?? '-',
                    ),
                  _InfoRow(
                    label: 'Specialty',
                    value: doctor['specialty']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Phone',
                    value: doctor['phone']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Rating',
                    value: ratingDisplayLabel(doctor['rating'] ?? '-'),
                  ),
                  _InfoRow(
                    label: 'Operational status',
                      value: operationalStatusLabel(
                        doctor['operational_status'],
                      ),
                  ),
                    if (_optionalStoredText(
                          doctor['operational_status_note'],
                        ) !=
                        null)
                    _InfoRow(
                      label: 'Status note',
                      value: doctor['operational_status_note'].toString(),
                    ),
                  _InfoRow(
                    label: 'Area',
                    value: doctor['area_name']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Clinic hours',
                    value: doctor['clinic_hours']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Detailed address',
                    value: doctor['address']?.toString() ?? '-',
                  ),
                   _InfoRow(
                     label: 'Nearest pharmacies',
                      value:
                          ((doctor['related_pharmacies'] as List?) ?? const [])
                                 .map((raw) => _asApiMap(raw)['name']?.toString())
                                 .whereType<String>()
                                 .join(', ')
                                 .isNotEmpty
                          ? ((doctor['related_pharmacies'] as List?) ??
                                    const [])
                                .map(
                                  (raw) => _asApiMap(raw)['name']?.toString(),
                                )
                                 .whereType<String>()
                                 .join(', ')
                             : doctor['nearest_pharmacy_name']?.toString() ?? '-',
                   ),
                  _InfoRow(
                    label: 'Representative',
                    value: doctor['representative_name']?.toString() ?? '-',
                  ),
                  _InfoRow(label: 'Supportive', value: supportive),
                    _InfoRow(
                      label: 'Social media interest',
                      value: socialMedia,
                    ),
                  _InfoRow(
                    label: 'Not supportive reason',
                    value: doctor['not_supportive_reason']?.toString() ?? '-',
                  ),
                  if ((doctor['related_pharmacies'] as List?)?.isNotEmpty ==
                      true) ...[
                    const Divider(),
                    const Text(
                       'Nearest pharmacies',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    ...((doctor['related_pharmacies'] as List?) ?? const [])
                        .map((raw) {
                          final related = _asApiMap(raw);
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(related['name']?.toString() ?? '-'),
                            subtitle: Text(
                              related['area_name']?.toString() ?? '',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PharmacistDetailsPage(
                                  pharmacyId: _asInt(related['id']),
                                  pharmacistName:
                                      related['name']?.toString() ?? '-',
                                ),
                              ),
                            ),
                          );
                        }),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 12),
            if (widget.doctorId != null)
              DoctorRelationshipsPanel(doctorId: widget.doctorId!),
          const SizedBox(height: 12),
          if (_doctorProfileId != null)
            OutlinedButton.icon(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => DoctorProfilePage(
                    profileId: _doctorProfileId!,
                    profileName: widget.doctorName,
                  ),
                ),
              ),
              icon: const Icon(Icons.group_outlined),
              label: const Text('Shared doctor profile & relationships'),
            ),
          OutlinedButton.icon(
            onPressed: () async {
              final updated = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => RepresentativeEntityEditPage(
                    entityType: 'Doctor',
                    doctorId: widget.doctorId,
                  ),
                ),
              );

              if (updated == true && context.mounted) {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DoctorDetailsPage(
                      doctorId: widget.doctorId,
                      doctorName: widget.doctorName,
                    ),
                  ),
                );
              }
            },
            icon: const Icon(Icons.edit),
            label: const Text('Edit Doctor Info'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => CustomerEventsPage(
                    doctorId: widget.doctorId,
                    customerName: widget.doctorName,
                    customerType: 'Doctor',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.event_note_outlined),
            label: const Text('Birthdays & Private Events'),
          ),
          const SizedBox(height: 16),
          if (widget.doctorId != null)
            LatestReportsCard(
              title: 'Visit Reports',
              reports: _reports,
              client: apiClient,
              target: ReportHistoryTarget.doctor(
                id: widget.doctorId!,
                customerName: widget.doctorName,
              ),
              onOpenReport: (report) => openCompletedReport(context, report),
              onReportsChanged: () {
                if (mounted) {
                  setState(() {
                    _reports = _loadReports(doctorId: widget.doctorId);
                  });
                }
              },
              onReportReadStateChanged: widget.onReportReadStateChanged,
              onViewAll: () async {
                await Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReportHistoryPage(
                      target: ReportHistoryTarget.doctor(
                        id: widget.doctorId!,
                        customerName: widget.doctorName,
                      ),
                      onOpenReport: (report) =>
                          openCompletedReport(context, report),
                      onReportReadStateChanged:
                          widget.onReportReadStateChanged,
                    ),
                  ),
                );
                if (mounted) {
                  setState(() {
                    _reports = _loadReports(doctorId: widget.doctorId);
                  });
                }
              },
            ),
          const SizedBox(height: 16),
          if (widget.doctorId != null)
            LatestGiftsCard(
              gifts: _gifts,
              target: GiftHistoryTarget.doctor(
                id: widget.doctorId!,
                customerName: widget.doctorName,
              ),
              onChanged: () {
                setState(() {
                  _gifts = loadGiftOccurrences(
                    apiClient,
                    GiftHistoryTarget.doctor(
                      id: widget.doctorId!,
                      customerName: widget.doctorName,
                    ),
                  );
                });
              },
              onViewAll: () async {
                await Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GiftHistoryPage(
                      target: GiftHistoryTarget.doctor(
                        id: widget.doctorId!,
                        customerName: widget.doctorName,
                      ),
                    ),
                  ),
                );
                if (mounted) {
                  setState(() {
                    _gifts = loadGiftOccurrences(
                      apiClient,
                      GiftHistoryTarget.doctor(
                        id: widget.doctorId!,
                        customerName: widget.doctorName,
                      ),
                    );
                  });
                }
              },
            ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: widget.doctorId == null
                ? null
                : () async {
                    final submitted = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AddVisitReportPage(
                          doctorId: widget.doctorId,
                          customerName: widget.doctorName,
                        ),
                      ),
                    );
                    if (submitted == true && mounted) {
                      setState(() {
                        _reports = _loadReports(doctorId: widget.doctorId);
                      });
                    }
                  },
            icon: const Icon(Icons.add),
            label: const Text('Add Visit Report'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.doctorId == null
                ? null
                : () async {
                    final added = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AddGiftPage(
                          doctorId: widget.doctorId,
                          customerName: widget.doctorName,
                        ),
                      ),
                    );
                    if (added == true && mounted) {
                      setState(() {
                        _gifts = loadGiftOccurrences(
                          apiClient,
                          GiftHistoryTarget.doctor(
                            id: widget.doctorId!,
                            customerName: widget.doctorName,
                          ),
                        );
                      });
                    }
                  },
            icon: const Icon(Icons.card_giftcard),
            label: const Text('Add Gift'),
          ),
        ],
      ),
      ),
    );
  }
}

class CustomerEventsPage extends StatefulWidget {
  final int? doctorId;
  final int? pharmacyId;
  final String customerName;
  final String customerType;

  const CustomerEventsPage({
    super.key,
    this.doctorId,
    this.pharmacyId,
    required this.customerName,
    required this.customerType,
  }) : assert((doctorId == null) != (pharmacyId == null));

  @override
  State<CustomerEventsPage> createState() => _CustomerEventsPageState();
}

class _CustomerEventsPageState extends State<CustomerEventsPage> {
  late Future<List<Map<String, dynamic>>> _events;

  @override
  void initState() {
    super.initState();
    _events = _loadEvents();
  }

  Future<List<Map<String, dynamic>>> _loadEvents() async {
    final path = widget.doctorId != null
        ? '/events/?doctor_id=${widget.doctorId}'
        : '/events/?pharmacy_id=${widget.pharmacyId}';
    final response = await apiClient.get(path);
    if (response.statusCode != 200) {
      throw Exception('Failed to load events: ${response.statusCode}');
    }
    return _decodeApiListBody(response.body);
  }

  void _refresh() => setState(() => _events = _loadEvents());

  Future<void> _addEvent() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CustomerEventFormPage(
          doctorId: widget.doctorId,
          pharmacyId: widget.pharmacyId,
          customerName: widget.customerName,
          customerType: widget.customerType,
        ),
      ),
    );

    if (saved == true && mounted) _refresh();
  }

  Future<void> _editEvent(Map<String, dynamic> event) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CustomerEventFormPage(
          doctorId: widget.doctorId,
          pharmacyId: widget.pharmacyId,
          customerName: widget.customerName,
          customerType: widget.customerType,
          existingEvent: event,
        ),
      ),
    );

    if (saved == true && mounted) _refresh();
  }

  Future<void> _deleteEvent(Map<String, dynamic> event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete event?'),
        content: Text('Delete “${event['title']}”?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final id = _asInt(event['id']);
    if (id == null) return;
    try {
      final response = await apiClient.delete('/events/$id/');
      if (response.statusCode != 204) {
        throw Exception('Delete failed: ${response.statusCode}');
      }
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Event deleted')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete the event.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Birthdays & Private Events'),
        actions: [
          IconButton(
            tooltip: 'Add Event',
            onPressed: _addEvent,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _events,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _EventLoadError(onRetry: _refresh);
          }
          final events = snapshot.data ?? [];
          if (events.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.event_busy_outlined, size: 64),
                    const SizedBox(height: 16),
                    Text(
                      'No events added for ${widget.customerName}',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _addEvent,
                      icon: const Icon(Icons.add),
                      label: const Text('Add First Event'),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: events.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final event = events[index];
              return _CustomerEventCard(
                event: event,
                onEdit: () => _editEvent(event),
                onDelete: () => _deleteEvent(event),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addEvent,
        icon: const Icon(Icons.add),
        label: const Text('Add Event'),
      ),
    );
  }
}

class CustomerEventFormPage extends StatefulWidget {
  final int? doctorId;
  final int? pharmacyId;
  final String customerName;
  final String customerType;
  final Map<String, dynamic>? existingEvent;

  const CustomerEventFormPage({
    super.key,
    this.doctorId,
    this.pharmacyId,
    required this.customerName,
    required this.customerType,
    this.existingEvent,
  }) : assert((doctorId == null) != (pharmacyId == null));

  @override
  State<CustomerEventFormPage> createState() => _CustomerEventFormPageState();
}

class _CustomerEventFormPageState extends State<CustomerEventFormPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController titleController;
  late final TextEditingController notesController;
  late String eventType;
  late DateTime selectedDate;
  late bool repeatYearly;
  bool isSaving = false;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    final event = widget.existingEvent;
    titleController = TextEditingController(text: event?['title'] ?? '');
    notesController = TextEditingController(text: event?['notes'] ?? '');
    eventType = event?['event_type']?.toString() ?? 'birthday';
    selectedDate =
        DateTime.tryParse(event?['event_date']?.toString() ?? '') ??
        DateTime.now();
    repeatYearly = event?['repeats_annually'] as bool? ?? true;
  }

  @override
  void dispose() {
    titleController.dispose();
    notesController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (date != null) setState(() => selectedDate = date);
  }

  Future<void> _save() async {
    if (!formKey.currentState!.validate()) return;
    setState(() {
      isSaving = true;
      errorMessage = null;
    });
    final body = <String, dynamic>{
      if (widget.doctorId != null) 'doctor': widget.doctorId,
      if (widget.pharmacyId != null) 'pharmacy': widget.pharmacyId,
      'event_type': eventType,
      'title': titleController.text.trim(),
      'event_date': _formatDate(selectedDate),
      'repeats_annually': repeatYearly,
      'notify_manager': true,
      'notes': notesController.text.trim(),
    };
    try {
      final existingEvent = widget.existingEvent;
      final id = existingEvent == null
          ? null
          : _requiredApiInt(existingEvent['id']);
      final response = id == null
          ? await apiClient.post('/events/', body: body)
          : await apiClient.patch('/events/$id/', body: body);
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('Save failed: ${response.statusCode}');
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isSaving = false;
        errorMessage = 'Could not save the event. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existingEvent != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit Event' : 'Add Event')),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(widget.customerName),
                subtitle: Text(widget.customerType),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: eventType,
              decoration: const InputDecoration(
                labelText: 'Event type',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'birthday', child: Text('Birthday')),
                DropdownMenuItem(
                  value: 'private_event',
                  child: Text('Private Event'),
                ),
              ],
              onChanged: (value) => setState(() => eventType = value!),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: titleController,
              decoration: const InputDecoration(
                labelText: 'Event title',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Event title is required'
                  : null,
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                side: BorderSide(color: Theme.of(context).colorScheme.outline),
                borderRadius: BorderRadius.circular(4),
              ),
              leading: const Icon(Icons.calendar_month_outlined),
              title: const Text('Event date'),
              subtitle: Text(_formatDate(selectedDate)),
              trailing: const Icon(Icons.edit_calendar_outlined),
              onTap: _pickDate,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Repeat every year'),
              subtitle: const Text('Useful for birthdays and annual occasions'),
              value: repeatYearly,
              onChanged: (value) => setState(() => repeatYearly = value),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: notesController,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            if (errorMessage != null) ...[
              Text(
                errorMessage!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton.icon(
              onPressed: isSaving ? null : _save,
              icon: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(
                isSaving
                    ? 'Saving...'
                    : editing
                    ? 'Save Changes'
                    : 'Save Event',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomerEventCard extends StatelessWidget {
  final Map<String, dynamic> event;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CustomerEventCard({
    required this.event,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final notes = event['notes']?.toString().trim() ?? '';
    final repeats = event['repeats_annually'] == true;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(
            event['event_type'] == 'birthday'
                ? Icons.cake_outlined
                : Icons.event_outlined,
          ),
        ),
        title: Text(event['title']?.toString() ?? 'Customer Event'),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${event['event_type_display'] ?? '-'} • ${event['event_date'] ?? '-'}',
              ),
              Text(repeats ? 'Repeats yearly' : 'Does not repeat'),
              if (notes.isNotEmpty) Text(notes),
            ],
          ),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit') onEdit();
            if (value == 'delete') onDelete();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

class _EventLoadError extends StatelessWidget {
  final VoidCallback onRetry;

  const _EventLoadError({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Could not load events.'),
          const SizedBox(height: 12),
          FilledButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class EventSchedulePage extends StatefulWidget {
  final String title;
  final String endpoint;
  final String emptyMessage;

  const EventSchedulePage({
    super.key,
    required this.title,
    required this.endpoint,
    required this.emptyMessage,
  });

  @override
  State<EventSchedulePage> createState() => _EventSchedulePageState();
}

class _EventSchedulePageState extends State<EventSchedulePage> {
  late Future<List<Map<String, dynamic>>> _events;

  @override
  void initState() {
    super.initState();
    _events = _loadEvents();
  }

  Future<List<Map<String, dynamic>>> _loadEvents() async {
    final response = await apiClient.get(widget.endpoint);
    if (response.statusCode != 200) {
      throw Exception('Failed to load events: ${response.statusCode}');
    }
    return _decodeApiListBody(response.body);
  }

  void _refresh() => setState(() => _events = _loadEvents());

  String _annualDate(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return 'Annual';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return 'Annual • ${months[date.month - 1]} ${date.day}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _events,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) return _EventLoadError(onRetry: _refresh);
          final events = snapshot.data ?? [];
          if (events.isEmpty) return Center(child: Text(widget.emptyMessage));
          return RefreshIndicator(
            onRefresh: () async => _refresh(),
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: events.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final event = events[index];
                final repeats = event['repeats_annually'] == true;
                final notes = event['notes']?.toString().trim() ?? '';
                final customerType = event['customer_type']?.toString() ?? '';
                final customerTypeLabel = customerType.isEmpty
                    ? 'Customer'
                    : '${customerType[0].toUpperCase()}${customerType.substring(1)}';
                return Card(
                  child: ListTile(
                    leading: Icon(
                      event['event_type'] == 'birthday'
                          ? Icons.cake_outlined
                          : Icons.event_outlined,
                    ),
                    title: Text(event['title']?.toString() ?? '-'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${event['customer_name'] ?? '-'} • $customerTypeLabel',
                        ),
                        Text(event['event_type_display']?.toString() ?? '-'),
                        Text(
                          repeats
                              ? _annualDate(event['event_date'])
                              : event['event_date']?.toString() ?? '-',
                        ),
                        if (notes.isNotEmpty) Text(notes),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _InfoCard({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Divider(),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 3),
          Text(value),
        ],
      ),
    );
  }
}

Future<List<CompletedVisitReport>> _loadReports({
  int? doctorId,
  int? pharmacyId,
}) async {
  if (doctorId == null && pharmacyId == null) return [];
  final path = doctorId != null
      ? '/reports/?doctor_id=$doctorId'
      : '/reports/?pharmacy_id=$pharmacyId';
  final response = await apiClient.get(path);
  if (response.statusCode != 200) {
    throw Exception('Failed to load reports: ${response.statusCode}');
  }
  return parseCompletedReportsBody(response.body);
}

Future<void> openCompletedReport(
  BuildContext context,
  CompletedVisitReport report,
) {
  final role = AppSession.user?['role']?.toString();
  if ((role == 'representative' ||
          role == 'general_manager' ||
          role == 'manager') &&
      report.id != null) {
    return Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminRecentReportDetailsPage(
          reportId: report.id!,
          allowEdit: role == 'representative',
          onStateChanged: ({bool? isRead, bool? isBookmarked}) async {
            final response = await apiClient.patch(
              '/reports/${report.id}/state/',
              body: {'is_read': ?isRead, 'is_bookmarked': ?isBookmarked},
            );
            if (response.statusCode != 200) {
              throw Exception('Could not update report state.');
            }
          },
        ),
      ),
    );
  }
  return Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ReportDetailsPage(
        customerName: report.customerName,
        date: reportDateText(report.visitDate),
        reportText: report.text,
      ),
    ),
  );
}

Future<void> _openCelebrationReport(BuildContext context, int reportId) {
  return Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => AdminRecentReportDetailsPage(
        reportId: reportId,
        onStateChanged: ({bool? isRead, bool? isBookmarked}) async {
          final response = await apiClient.patch(
            '/reports/$reportId/state/',
            body: {'is_read': ?isRead, 'is_bookmarked': ?isBookmarked},
          );
          if (response.statusCode != 200) {
            throw Exception('Could not update report state.');
          }
        },
      ),
    ),
  );
}

class ReportDetailsPage extends StatelessWidget {
  final String? customerName;
  final String date;
  final String reportText;

  const ReportDetailsPage({
    super.key,
    this.customerName,
    required this.date,
    required this.reportText,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report Details')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ListView(
              children: [
                if (customerName?.trim().isNotEmpty == true) ...[
                  Text(
                    customerName!,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  date,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Divider(),
                Text(reportText, style: const TextStyle(fontSize: 16)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AddVisitReportPage extends StatefulWidget {
  final int? doctorId;
  final int? pharmacyId;
  final String customerName;
  final Map<String, dynamic>? existingDraft;
  final Map<String, dynamic>? existingReport;

  const AddVisitReportPage({
    super.key,
    this.doctorId,
    this.pharmacyId,
    required this.customerName,
    this.existingDraft,
    this.existingReport,
  }) : assert((doctorId == null) != (pharmacyId == null));

  @override
  State<AddVisitReportPage> createState() => _AddVisitReportPageState();
}

class _AddVisitReportPageState extends State<AddVisitReportPage> {
  late final TextEditingController dateController;
  late final TextEditingController reportController;
  late final TextEditingController questionController;
  Timer? _autosaveTimer;
  int? draftId;
  bool _hasSessionEdits = false;
  bool _hasUnsavedChanges = false;
  int _editRevision = 0;
  bool isSubmitting = false;
  bool isSavingDraft = false;
  bool _saveQueued = false;
  bool _submitted = false;
  bool _isFinalizing = false;
  String? errorMessage;
  List<Map<String, dynamic>> productManagers = [];
  int? selectedProductManagerId;
  bool get _editingCompletedReport => widget.existingReport != null;

  @override
  void initState() {
    super.initState();

    final draft = widget.existingDraft ?? widget.existingReport;
    draftId = _asInt(draft?['id']);
    dateController = TextEditingController(
      text: draft?['visit_date']?.toString() ?? _formatDate(DateTime.now()),
    );
    reportController = TextEditingController(
      text: draft?['report']?.toString() ?? '',
    );
    final questions = (draft?['product_questions'] as List?) ?? const [];
    final firstQuestion = questions.isNotEmpty
        ? _asApiMap(questions.first)
        : null;
    questionController = TextEditingController(
      text: firstQuestion?['question_text']?.toString() ?? '',
    );
    selectedProductManagerId = _asInt(
      firstQuestion?['assigned_product_manager'],
    );
    dateController.addListener(_handleChanged);
    reportController.addListener(_handleChanged);
    questionController.addListener(_handleChanged);
    _loadProductManagers();
  }

  Future<void> _loadProductManagers() async {
    try {
      final response = await apiClient.get('/product-managers/');
      if (response.statusCode != 200 || !mounted) return;
      final managers = _decodeApiList(
        _decodeApiJson(response.body),
        allowWrappedResults: true,
      );
      setState(() {
        productManagers = managers;
        if (managers.length == 1 && selectedProductManagerId == null) {
          selectedProductManagerId = _asInt(managers.first['id']);
        }
      });
    } catch (_) {}
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  void _handleChanged() {
    if (_submitted) return;
    if (mounted) {
      setState(() {
        _hasSessionEdits = true;
        _hasUnsavedChanges = true;
        _editRevision++;
      });
    }
    _autosaveTimer?.cancel();
    if (_editingCompletedReport) return;
    if (reportController.text.trim().isNotEmpty) {
      _autosaveTimer = Timer(
        const Duration(seconds: 2),
        () => _saveDraft(showMessage: false),
      );
    }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    dateController.removeListener(_handleChanged);
    reportController.removeListener(_handleChanged);
    questionController.removeListener(_handleChanged);
    dateController.dispose();
    reportController.dispose();
    questionController.dispose();

    super.dispose();
  }

  Map<String, dynamic> _payload({required bool isDraft}) {
    return {
      if (widget.doctorId != null) 'doctor': widget.doctorId,
      if (widget.pharmacyId != null) 'pharmacy': widget.pharmacyId,
      'visit_date': dateController.text.trim(),
      'report': reportController.text.trim(),
      'is_draft': isDraft,
    };
  }

  Future<bool> _saveDraft({bool showMessage = true}) async {
    if (_editingCompletedReport) return false;
    final reportText = reportController.text.trim();
    final visitDate = dateController.text.trim();
    final savingRevision = _editRevision;

    if (reportText.isEmpty) {
      if (showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Write part of the report before saving a draft'),
          ),
        );
      }

      return false;
    }
    if (visitDate.isEmpty || _submitted || _isFinalizing) return false;
    if (isSavingDraft) {
      _saveQueued = true;
      return false;
    }

    _autosaveTimer?.cancel();
    setState(() {
      isSavingDraft = true;
      errorMessage = null;
    });
    try {
      final targetDraftId = widget.existingReport != null
          ? _requiredApiInt(widget.existingReport?['id'])
          : widget.existingDraft == null
          ? draftId
          : _requiredApiInt(widget.existingDraft?['id']);
      final response = targetDraftId == null
          ? await apiClient.post('/reports/', body: _payload(isDraft: true))
          : await apiClient.patch(
              '/reports/$targetDraftId/',
              body: _payload(isDraft: true),
            );
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('Save failed: ${response.statusCode}');
      }
      final saved = _decodeApiMap(response.body);
      draftId = _asInt(saved['id']);
      if (draftId == null) {
        throw const ApiResponseFormatException();
      }
      if (!mounted) return true;
      setState(() {
        _hasUnsavedChanges = savingRevision != _editRevision;
        isSavingDraft = false;
      });
      if (showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Draft saved successfully')),
        );
      }
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          isSavingDraft = false;
          errorMessage = 'Could not save the draft. Please try again.';
        });
      }
      return false;
    } finally {
      if (_saveQueued && !_submitted && !_isFinalizing) {
        _saveQueued = false;
        Future.microtask(() => _saveDraft(showMessage: false));
      }
    }
  }

  Future<void> _submitReport() async {
    final reportText = reportController.text.trim();
    final visitDate = dateController.text.trim();

    if (visitDate.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Visit date is required')));

      return;
    }

    if (reportText.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Report text is required')));

      return;
    }

    setState(() {
      isSubmitting = true;
      errorMessage = null;
    });
    _isFinalizing = true;
    _autosaveTimer?.cancel();
    while (isSavingDraft) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      final targetDraftId = widget.existingDraft == null
          ? draftId
          : _requiredApiInt(widget.existingDraft?['id']);
      final response = targetDraftId == null
          ? await apiClient.post('/reports/', body: _payload(isDraft: false))
          : await apiClient.patch(
              '/reports/$targetDraftId/',
              body: _payload(isDraft: false),
            );
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('Submit failed: ${response.statusCode}');
      }
      final submitted = _decodeApiMap(response.body);
      final submittedId = _asInt(submitted['id']) ?? targetDraftId;
      final questionText = questionController.text.trim();
      if (questionText.isNotEmpty && !_editingCompletedReport) {
        if (selectedProductManagerId == null || submittedId == null) {
          throw Exception('Select a Product Manager for the question.');
        }
        final questionResponse = await apiClient.post(
          '/product-questions/',
          body: {
          'report': submittedId,
          'assigned_product_manager': selectedProductManagerId,
          'question_text': questionText,
          },
        );
        if (questionResponse.statusCode != 201) {
          throw Exception(
            'The report was submitted, but the Product Manager question could not be created.',
          );
        }
      }
      _submitted = true;
      if (!mounted) return;
      setState(() {
        isSubmitting = false;
        _hasSessionEdits = false;
        _hasUnsavedChanges = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Report submitted successfully')),
      );
      Navigator.pop(context, true);
    } catch (_) {
      _isFinalizing = false;
      if (!mounted) return;
      setState(() {
        isSubmitting = false;
        errorMessage = 'Could not submit the report. Please try again.';
      });
    }
  }

  Future<bool> _handleExit() async {
    if (!_hasSessionEdits || _submitted) {
      return true;
    }

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Save report as draft?'),
          content: const Text(
            'You have an unfinished report. You can save it and continue later.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, 'stay');
              },
              child: const Text('Continue Editing'),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, 'discard');
              },
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext, 'save');
              },
              child: const Text('Save Draft'),
            ),
          ],
        );
      },
    );

    if (result == 'save') {
      _autosaveTimer?.cancel();
      _saveQueued = false;
      while (isSavingDraft) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!mounted) return false;

      final saved = await _saveDraft(showMessage: false);
      if (saved) {
        _isFinalizing = true;
        _saveQueued = false;
        if (mounted) {
          setState(() {
            _hasSessionEdits = false;
            _hasUnsavedChanges = false;
          });
        }
      }
      return saved;
    }

    if (result == 'discard') {
      _autosaveTimer?.cancel();
      _saveQueued = false;
      _isFinalizing = true;
      while (isSavingDraft) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      final id = draftId;
      if (id == null) {
        if (mounted) {
          setState(() {
            _hasSessionEdits = false;
            _hasUnsavedChanges = false;
          });
        }
        return true;
      }
      try {
        final response = await apiClient.delete('/reports/$id/');
        if (response.statusCode != 200 && response.statusCode != 204) {
          throw Exception('Delete failed: ${response.statusCode}');
        }
        draftId = null;
        if (mounted) {
          setState(() {
            _hasSessionEdits = false;
            _hasUnsavedChanges = false;
          });
        }
        return true;
      } catch (_) {
        _isFinalizing = false;
        if (mounted) {
          setState(() {
            errorMessage = 'Could not discard the draft. Please try again.';
          });
        }
        return false;
      }
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasSessionEdits,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        final canLeave = await _handleExit();

        if (canLeave && context.mounted) {
          Navigator.pop(context, false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _editingCompletedReport ? 'Edit Visit Report' : 'Add Visit Report',
          ),
          actions: [
            IconButton(
              tooltip: 'Save Draft',
              onPressed: _saveDraft,
              icon: const Icon(Icons.save_outlined),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Text(
                widget.customerName,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 16),

              TextField(
                controller: dateController,
                readOnly: true,
                onTap: () async {
                  final initial =
                      DateTime.tryParse(dateController.text) ?? DateTime.now();
                  final selected = await showDatePicker(
                    context: context,
                    initialDate: initial,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (selected != null) {
                    dateController.text = _formatDate(selected);
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Visit date',
                  hintText: 'YYYY-MM-DD',
                  prefixIcon: Icon(Icons.calendar_today_outlined),
                  border: OutlineInputBorder(),
                ),
              ),

              const SizedBox(height: 16),

              TextField(
                controller: reportController,
                minLines: 8,
                maxLines: null,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Report',
                  hintText: 'Write the visit details...',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
              ),

              const SizedBox(height: 16),
              TextField(
                controller: questionController,
                readOnly: _editingCompletedReport,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Question for Product Manager (optional)',
                  hintText:
                      'Ask a product-related question after submitting this report...',
                  border: OutlineInputBorder(),
                ),
              ),
              if (questionController.text.trim().isNotEmpty &&
                  productManagers.length != 1) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue:
                      productManagers.any(
                        (m) => _asInt(m['id']) == selectedProductManagerId,
                      )
                      ? selectedProductManagerId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Assign Product Manager',
                    border: OutlineInputBorder(),
                  ),
                  items: productManagers
                      .map(
                        (m) => DropdownMenuItem<int>(
                          value: _asInt(m['id']),
                          child: Text(m['name']?.toString() ?? '-'),
                        ),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => selectedProductManagerId = value),
                ),
              ],

              const SizedBox(height: 12),

              if (errorMessage != null) ...[
                Text(
                  errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                children: [
                  Icon(
                    isSavingDraft
                        ? Icons.cloud_upload_outlined
                        : _hasUnsavedChanges
                        ? Icons.sync_outlined
                        : Icons.cloud_done_outlined,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isSavingDraft
                        ? 'Saving draft...'
                        : _hasUnsavedChanges
                        ? 'Unsaved changes'
                        : 'Changes saved',
                  ),
                ],
              ),

              const SizedBox(height: 24),

              OutlinedButton.icon(
                onPressed: isSavingDraft || isSubmitting ? null : _saveDraft,
                icon: const Icon(Icons.drafts_outlined),
                label: const Text('Save as Draft'),
              ),

              const SizedBox(height: 12),

              FilledButton.icon(
                onPressed: isSubmitting ? null : _submitReport,
                icon: isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_circle_outline),
                label: Text(isSubmitting ? 'Submitting...' : 'Submit Report'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AddGiftPage extends StatefulWidget {
  final int? doctorId;
  final int? pharmacyId;
  final String customerName;

  const AddGiftPage({
    super.key,
    this.doctorId,
    this.pharmacyId,
    required this.customerName,
  }) : assert((doctorId == null) != (pharmacyId == null));

  @override
  State<AddGiftPage> createState() => _AddGiftPageState();
}

class _AddGiftPageState extends State<AddGiftPage> {
  late final TextEditingController giftTypeController;
  late final TextEditingController giftDateController;
  late final TextEditingController notesController;
  String recurrenceFrequency = 'none';
  bool isSaving = false;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    giftTypeController = TextEditingController();
    giftDateController = TextEditingController(
      text: _formatDate(DateTime.now()),
    );
    notesController = TextEditingController();
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final initial =
        DateTime.tryParse(giftDateController.text) ?? DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null) giftDateController.text = _formatDate(selected);
  }

  Future<void> _saveGift() async {
    final giftType = giftTypeController.text.trim();
    final giftDate = giftDateController.text.trim();
    if (giftType.isEmpty || giftDate.isEmpty) {
      setState(() {
        errorMessage = giftType.isEmpty
            ? 'Gift type is required.'
            : 'Gift date is required.';
      });
      return;
    }
    if (DateTime.tryParse(giftDate) == null) {
      setState(() => errorMessage = 'Choose a valid gift date.');
      return;
    }

    setState(() {
      isSaving = true;
      errorMessage = null;
    });
    try {
      final response = await apiClient.post(
        '/gifts/',
        body: {
          if (widget.doctorId != null) 'doctor': widget.doctorId,
          if (widget.pharmacyId != null) 'pharmacy': widget.pharmacyId,
          'gift_type': giftType,
          'gift_date': giftDate,
          'is_periodic': recurrenceFrequency != 'none',
          'recurrence_frequency': recurrenceFrequency,
          'delivered': false,
          'notes': notesController.text.trim(),
        },
      );
      if (response.statusCode != 201) {
        throw Exception('Gift save failed: ${response.statusCode}');
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isSaving = false;
        errorMessage = 'Could not save the gift. Please try again.';
      });
    }
  }

  @override
  void dispose() {
    giftTypeController.dispose();
    giftDateController.dispose();
    notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add Gift')),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: ListView(
          children: [
            Text(
              widget.customerName,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: giftTypeController,
              decoration: const InputDecoration(
                labelText: 'Gift type',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: giftDateController,
              readOnly: true,
              onTap: _pickDate,
              decoration: const InputDecoration(
                labelText: 'Gift date',
                hintText: 'YYYY-MM-DD',
                prefixIcon: Icon(Icons.calendar_today_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: recurrenceFrequency,
              decoration: const InputDecoration(
                labelText: 'Gift recurrence',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'none', child: Text('One time only')),
                DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
                DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
                DropdownMenuItem(
                  value: 'every_three_months',
                  child: Text('Every 3 months'),
                ),
                DropdownMenuItem(
                  value: 'every_four_months',
                  child: Text('Every 4 months'),
                ),
                DropdownMenuItem(
                  value: 'every_six_months',
                  child: Text('Every 6 months'),
                ),
                DropdownMenuItem(value: 'yearly', child: Text('Every year')),
              ],
              onChanged: (value) {
                setState(() {
                  recurrenceFrequency = value!;
                });
              },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: notesController,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            if (errorMessage != null) ...[
              Text(
                errorMessage!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton.icon(
              onPressed: isSaving ? null : _saveGift,
              icon: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(isSaving ? 'Saving...' : 'Save Gift'),
            ),
          ],
          ),
        ),
      ),
    );
  }
}

class EditDoctorInfoPage extends StatefulWidget {
  final int? doctorId;
  final String doctorName;

  const EditDoctorInfoPage({
    super.key,
    this.doctorId,
    required this.doctorName,
  });

  @override
  State<EditDoctorInfoPage> createState() => _EditDoctorInfoPageState();
}

class _EditDoctorInfoPageState extends State<EditDoctorInfoPage> {
  String rating = 'A+';
  bool? supportive;
  bool socialMediaInterested = false;

  final phoneController = TextEditingController();
  final clinicHoursController = TextEditingController();
  final locationNotesController = TextEditingController();
  final reasonController = TextEditingController();

  bool isLoading = true;
  String? loadError;
  bool isSaving = false;
  String? saveError;

  @override
  void initState() {
    super.initState();
    _loadDoctor();
  }

  Future<void> _loadDoctor() async {
    if (widget.doctorId == null) {
      setState(() {
        isLoading = false;
        loadError = 'Doctor ID is missing.';
      });
      return;
    }

    try {
      final response = await apiClient.get('/doctors/${widget.doctorId}/');

      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          isLoading = false;
          loadError = 'Failed to load doctor: ${response.statusCode}';
        });
        return;
      }

      final doctor = _decodeApiMap(response.body);

      final backendRating = doctor['rating']?.toString();

      setState(() {
        if (backendRating == 'A+' ||
            backendRating == 'A' ||
            backendRating == 'B' ||
            backendRating == 'C' ||
            backendRating == 'UNRATED') {
          rating = backendRating!;
        }

        supportive = _supportStatusValue(doctor['is_supportive']);

        socialMediaInterested = doctor['interested_in_social_media'] == true;

        phoneController.text = doctor['phone']?.toString() ?? '';
        clinicHoursController.text = doctor['clinic_hours']?.toString() ?? '';
        locationNotesController.text =
            doctor['location_notes']?.toString() ?? '';

        reasonController.text =
            doctor['not_supportive_reason']?.toString() ?? '';

        isLoading = false;
        loadError = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
        loadError = 'Could not load doctor data.';
      });
    }
  }

  Future<void> _saveDoctor() async {
    if (widget.doctorId == null) {
      return;
    }

    final reason = reasonController.text.trim();

    if (supportive == false && reason.isEmpty) {
      setState(() {
        saveError = 'Reason is required when the doctor is not supportive.';
      });
      return;
    }

    setState(() {
      isSaving = true;
      saveError = null;
    });

    try {
      final response = await apiClient.patch(
        '/doctors/${widget.doctorId}/',
        body: {
          'phone': phoneController.text.trim(),
          'clinic_hours': clinicHoursController.text.trim(),
          'location_notes': locationNotesController.text.trim(),
          'rating': rating,
          'is_supportive': supportive,
          'interested_in_social_media': socialMediaInterested,
          'not_supportive_reason': supportive == true ? null : reason,
        },
      );

      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          saveError = 'Failed to save doctor: ${response.statusCode}';
        });
        return;
      }

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        saveError = 'Could not save doctor information.';
      });
    } finally {
      if (mounted) {
        setState(() {
          isSaving = false;
        });
      }
    }
  }

  @override
  void dispose() {
    phoneController.dispose();
    clinicHoursController.dispose();
    locationNotesController.dispose();
    reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Doctor Info')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Doctor Info')),
        body: Center(child: Text(loadError!)),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Edit Doctor Info')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            Text(
              widget.doctorName,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 16),

            TextField(
              controller: phoneController,
              maxLength: kCustomerPhoneMaxLength,
              decoration: const InputDecoration(
                labelText: 'Phone',
                border: OutlineInputBorder(),
              ),
            ),

            const SizedBox(height: 16),
            TextField(
              controller: clinicHoursController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Clinic hours (this location)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: locationNotesController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Location notes',
                border: OutlineInputBorder(),
              ),
            ),

            const SizedBox(height: 16),

            DropdownButtonFormField<String>(
              value: rating,
              decoration: const InputDecoration(
                labelText: 'Doctor rating',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'A+', child: Text('A+')),
                DropdownMenuItem(value: 'A', child: Text('A')),
                DropdownMenuItem(value: 'B', child: Text('B')),
                DropdownMenuItem(value: 'C', child: Text('C')),
                DropdownMenuItem(value: 'UNRATED', child: Text('غير مقيّم')),
              ],
              onChanged: (value) {
                setState(() {
                  rating = value!;
                });
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _supportStatusSelection(supportive),
              decoration: const InputDecoration(
                labelText: 'Support status',
                border: OutlineInputBorder(),
              ),
              items: _supportStatusItems,
              onChanged: (value) {
                setState(() {
                  supportive = _supportStatusValue(value);
                });
              },
            ),
            SwitchListTile(
              value: socialMediaInterested,
              onChanged: (value) {
                setState(() {
                  socialMediaInterested = value;
                });
              },
              title: const Text('Social media interested'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: reasonController,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Reason if not supportive',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            if (saveError != null) ...[
              Text(
                saveError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],

            FilledButton(
              onPressed: isSaving ? null : _saveDoctor,
              child: Text(isSaving ? 'Saving...' : 'Save Doctor Info'),
            ),
          ],
        ),
      ),
    );
  }
}

class GiftRemindersPage extends StatefulWidget {
  const GiftRemindersPage({super.key});

  @override
  State<GiftRemindersPage> createState() => _GiftRemindersPageState();
}

class _GiftRemindersPageState extends State<GiftRemindersPage> {
  late Future<List<Map<String, dynamic>>> _reminders;
  final Set<int> _deliveringIds = {};

  @override
  void initState() {
    super.initState();
    _reminders = _loadReminders();
  }

  Future<List<Map<String, dynamic>>> _loadReminders() async {
    final response = await apiClient.get('/gifts/reminders/due/');
    if (response.statusCode != 200) {
      throw Exception('Failed to load gift reminders: ${response.statusCode}');
    }
    return _decodeApiListBody(response.body);
  }

  void _refresh() => setState(() => _reminders = _loadReminders());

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
      final response = await apiClient.patch(
        '/gifts/$id/',
        body: {'delivered': true},
      );
      if (response.statusCode != 200) {
        throw Exception('Delivery update failed: ${response.statusCode}');
      }
      if (!mounted) return;
      _refresh();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not mark the gift delivered.')),
      );
    } finally {
      if (mounted) setState(() => _deliveringIds.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Gift Reminders')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _reminders,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not load gift reminders.'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              ),
            );
          }
          final reminders = snapshot.data ?? [];
          if (reminders.isEmpty) {
            return const Center(child: Text('No gift reminders due'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: reminders.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, index) {
              final gift = reminders[index];
              final id = _asInt(gift['id']);
              final periodic = gift['is_periodic'] == true;
              final notes = gift['notes']?.toString().trim() ?? '';
              final customerType = gift['customer_type']?.toString() ?? '';
              final typeLabel = customerType.isEmpty
                  ? 'Customer'
                  : '${customerType[0].toUpperCase()}${customerType.substring(1)}';
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        gift['customer_name']?.toString() ?? '-',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(typeLabel),
                      const SizedBox(height: 8),
                      Text('Gift: ${gift['gift_type'] ?? '-'}'),
                      Text('Due date: ${gift['gift_date'] ?? '-'}'),
                      Text('Status: ${gift['status'] ?? 'overdue'}'),
                      if (periodic)
                        Text(
                          'Recurrence: ${gift['recurrence_display'] ?? gift['recurrence_frequency'] ?? '-'}',
                        ),
                      if (notes.isNotEmpty) Text('Notes: $notes'),
                      if (id != null) ...[
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: _deliveringIds.contains(id)
                              ? null
                              : () => _markDelivered(id),
                          icon: _deliveringIds.contains(id)
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check_circle_outline),
                          label: Text(
                            _deliveringIds.contains(id)
                                ? 'Marking...'
                                : 'Mark Delivered',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class NotSupportiveDoctorsPage extends StatefulWidget {
  const NotSupportiveDoctorsPage({super.key});

  @override
  State<NotSupportiveDoctorsPage> createState() =>
      _NotSupportiveDoctorsPageState();
}

class _NotSupportiveDoctorsPageState extends State<NotSupportiveDoctorsPage> {
  List<Map<String, dynamic>> doctors = [];
  bool loading = true;
  String? error;
  String search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await apiClient.get('/doctors/');
      if (response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not load doctors.'),
        );
      }
      final loaded = _decodeApiList(
        _decodeApiJson(response.body),
        allowWrappedResults: true,
      ).where((doctor) => doctor['is_supportive'] == false).toList();
      if (loaded.any(
        (doctor) =>
            _asInt(doctor['id']) == null ||
            (doctor['name']?.toString().trim().isEmpty ?? true),
      )) {
        throw const ApiResponseFormatException();
      }
      if (!mounted) return;
      setState(() {
        doctors = loaded;
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception is ApiResponseFormatException
            ? ApiResponseFormatException.message
            : _exceptionMessage(exception, 'Could not load doctors.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = normalizeSmartSearch(search);
    final filtered = doctors.where((doctor) {
      final searchable = [
        doctor['name'],
        doctor['specialty'],
        doctor['area_name'],
        doctor['not_supportive_reason'],
      ];
      return smartSearchMatches(searchable, query);
    }).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Not Supportive Doctors')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search',
                      hintText: 'Name, specialty, area or reason',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => search = value),
                  ),
                  const SizedBox(height: 16),
                  if (filtered.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          child: Text('No not supportive doctors found'),
                        ),
                      ),
                    ),
                  ...filtered.map((doctor) {
                    final specialty = doctor['specialty']?.toString().trim();
                    final area = doctor['area_name']?.toString().trim();
                    final reason = doctor['not_supportive_reason']
                        ?.toString()
                        .trim();
                    final details = [
                      if (specialty?.isNotEmpty == true) specialty!,
                      if (area?.isNotEmpty == true) area!,
                      if (reason?.isNotEmpty == true) reason!,
                    ];
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.person_off),
                        title: Text(doctor['name'].toString()),
                        subtitle: details.isEmpty
                            ? null
                            : Text(details.join(' • ')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DoctorDetailsPage(
                              doctorId: _asInt(doctor['id'])!,
                              doctorName: doctor['name'].toString(),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}

class TodayReportsPage extends StatefulWidget {
  const TodayReportsPage({super.key});

  @override
  State<TodayReportsPage> createState() => _TodayReportsPageState();
}

class _TodayReportsPageState extends State<TodayReportsPage> {
  late Future<List<Map<String, dynamic>>> _reports;

  @override
  void initState() {
    super.initState();
    _reports = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final response = await apiClient.get('/dashboard/today-reports/');
    if (response.statusCode != 200) throw Exception();
    return _decodeApiListBody(response.body);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Today Reports')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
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
                  const Text('Could not load today reports.'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => setState(() => _reports = _load()),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            );
          }
          final reports = snapshot.data ?? [];
          if (reports.isEmpty) {
            return const Center(child: Text('No completed reports today.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: reports.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, index) {
              final report = reports[index];
              final type = report['customer_type']?.toString() ?? '';
              final reportId = _asInt(report['id']);
              final role = AppSession.user?['role']?.toString();
              final canUseReportDetail =
                  reportId != null &&
                  (role == 'representative' || role == 'general_manager');
              return ListTile(
                leading: const Icon(Icons.description),
                title: Text(report['customer_name']?.toString() ?? '-'),
                subtitle: Text(
                  '${type.isEmpty ? '' : '${type[0].toUpperCase()}${type.substring(1)} • '}'
                  '${report['visit_date'] ?? '-'}\n${report['report'] ?? ''}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => canUseReportDetail
                        ? AdminRecentReportDetailsPage(
                            reportId: reportId,
                            allowEdit: role == 'representative',
                            onStateChanged:
                                ({bool? isRead, bool? isBookmarked}) async {
                                  final response = await apiClient.patch(
                                    '/reports/$reportId/state/',
                                    body: {
                                      'is_read': ?isRead,
                                      'is_bookmarked': ?isBookmarked,
                                    },
                                  );
                                  if (response.statusCode != 200) {
                                    throw Exception(
                                      'Could not update report state.',
                                    );
                                  }
                                },
                          )
                        : ReportDetailsPage(
                            customerName: report['customer_name']?.toString(),
                            date: report['visit_date']?.toString() ?? '-',
                            reportText: report['report']?.toString() ?? '',
                          ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class EditPharmacistInfoPage extends StatefulWidget {
  final int? pharmacyId;
  final String pharmacistName;

  const EditPharmacistInfoPage({
    super.key,
    this.pharmacyId,
    required this.pharmacistName,
  });

  @override
  State<EditPharmacistInfoPage> createState() => _EditPharmacistInfoPageState();
}

class _EditPharmacistInfoPageState extends State<EditPharmacistInfoPage> {
  final phoneController = TextEditingController();
  final reasonController = TextEditingController();
  String rating = 'A';
  bool? supportive;
  bool socialMediaInterested = false;
  bool isLoading = true;
  String? loadError;
  bool isSaving = false;
  String? saveError;

  @override
  void initState() {
    super.initState();
    _loadPharmacy();
  }

  Future<void> _loadPharmacy() async {
    if (widget.pharmacyId == null) {
      setState(() {
        isLoading = false;
        loadError = 'Pharmacy ID is missing.';
      });
      return;
    }

    try {
      final response = await apiClient.get('/pharmacies/${widget.pharmacyId}/');
      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          isLoading = false;
          loadError = 'Failed to load pharmacy: ${response.statusCode}';
        });
        return;
      }

      final pharmacy = _decodeApiMap(response.body);
      final backendRating = pharmacy['rating']?.toString();

      setState(() {
        if (backendRating == 'A+' ||
            backendRating == 'A' ||
            backendRating == 'B' ||
            backendRating == 'C' ||
            backendRating == 'UNRATED') {
          rating = backendRating!;
        }
        supportive = _supportStatusValue(pharmacy['is_supportive']);
        socialMediaInterested = pharmacy['interested_in_social_media'] == true;
        phoneController.text = pharmacy['phone']?.toString() ?? '';
        reasonController.text =
            pharmacy['not_supportive_reason']?.toString() ?? '';
        isLoading = false;
        loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        loadError = 'Could not load pharmacy data.';
      });
    }
  }

  Future<void> _savePharmacy() async {
    if (widget.pharmacyId == null) return;

    final reason = reasonController.text.trim();
    if (supportive == false && reason.isEmpty) {
      setState(() {
        saveError = 'Reason is required when the pharmacy is not supportive.';
      });
      return;
    }

    setState(() {
      isSaving = true;
      saveError = null;
    });

    try {
      final response = await apiClient.patch(
        '/pharmacies/${widget.pharmacyId}/',
        body: {
          'phone': phoneController.text.trim(),
          'rating': rating,
          'is_supportive': supportive,
          'interested_in_social_media': socialMediaInterested,
          'not_supportive_reason': supportive == true ? null : reason,
        },
      );
      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          saveError = 'Failed to save pharmacy: ${response.statusCode}';
        });
        return;
      }

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saveError = 'Could not save pharmacy information.';
      });
    } finally {
      if (mounted) {
        setState(() {
          isSaving = false;
        });
      }
    }
  }

  @override
  void dispose() {
    phoneController.dispose();
    reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Pharmacist Info')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Pharmacist Info')),
        body: Center(child: Text(loadError!)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Edit Pharmacist Info')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            Text(
              widget.pharmacistName,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: phoneController,
              maxLength: kCustomerPhoneMaxLength,
              decoration: const InputDecoration(
                labelText: 'Phone',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              value: rating,
              decoration: const InputDecoration(
                labelText: 'Rating',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'A+', child: Text('A+')),
                DropdownMenuItem(value: 'A', child: Text('A')),
                DropdownMenuItem(value: 'B', child: Text('B')),
                DropdownMenuItem(value: 'C', child: Text('C')),
                DropdownMenuItem(value: 'UNRATED', child: Text('غير مقيّم')),
              ],
              onChanged: (value) {
                setState(() {
                  rating = value!;
                });
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _supportStatusSelection(supportive),
              decoration: const InputDecoration(
                labelText: 'Support status',
                border: OutlineInputBorder(),
              ),
              items: _supportStatusItems,
              onChanged: (value) {
                setState(() {
                  supportive = _supportStatusValue(value);
                });
              },
            ),
            SwitchListTile(
              value: socialMediaInterested,
              onChanged: (value) {
                setState(() {
                  socialMediaInterested = value;
                });
              },
              title: const Text('Social media interested'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: reasonController,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: 'Reason if not supportive',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            if (saveError != null) ...[
              Text(
                saveError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton(
              onPressed: isSaving ? null : _savePharmacy,
              child: Text(isSaving ? 'Saving...' : 'Save Pharmacist Info'),
            ),
          ],
        ),
      ),
    );
  }
}

class RepresentativeLeavePage extends StatefulWidget {
  const RepresentativeLeavePage({super.key});

  @override
  State<RepresentativeLeavePage> createState() =>
      _RepresentativeLeavePageState();
}

class _RepresentativeLeavePageState extends State<RepresentativeLeavePage> {
  late Future<List<Map<String, dynamic>>> _leaves;
  final Set<int> _deletingIds = {};

  @override
  void initState() {
    super.initState();
    _leaves = _loadLeaves();
  }

  Future<List<Map<String, dynamic>>> _loadLeaves() async {
    final response = await apiClient.get('/leaves/');
    if (response.statusCode != 200) {
      throw Exception('Failed to load leave records: ${response.statusCode}');
    }
    return _decodeApiListBody(response.body);
  }

  void _refresh() => setState(() => _leaves = _loadLeaves());

  Future<void> _openForm({Map<String, dynamic>? leave}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => LeaveFormPage(existingLeave: leave)),
    );
    if (saved != true || !mounted) return;
    _refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(leave == null ? 'Leave added' : 'Leave updated')),
    );
  }

  Future<void> _deleteLeave(Map<String, dynamic> leave) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Leave?'),
        content: const Text('Delete this leave record?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final id = _asInt(leave['id']);
    if (id == null) return;
    setState(() => _deletingIds.add(id));
    try {
      final response = await apiClient.delete('/leaves/$id/');
      if (response.statusCode != 204) {
        throw Exception('Delete failed: ${response.statusCode}');
      }
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Leave deleted')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete the leave record.')),
      );
    } finally {
      if (mounted) setState(() => _deletingIds.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Leave Records'),
        actions: [
          IconButton(
            tooltip: 'Add Leave',
            onPressed: _openForm,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _leaves,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not load leave records.'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              ),
            );
          }
          final leaves = snapshot.data ?? [];
          if (leaves.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No leave records'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _openForm,
                    icon: const Icon(Icons.add),
                    label: const Text('Add Leave'),
                  ),
                ],
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: leaves.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final leave = leaves[index];
              final id = _asInt(leave['id']);
              final reason = leave['reason']?.toString().trim() ?? '';
              return Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.beach_access_outlined),
                  ),
                  title: Text(
                    '${leave['start_date'] ?? '-'} to ${leave['end_date'] ?? '-'}',
                  ),
                  subtitle: reason.isEmpty ? null : Text(reason),
                  trailing: id != null && _deletingIds.contains(id)
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : PopupMenuButton<String>(
                          onSelected: (value) {
                            if (value == 'edit') _openForm(leave: leave);
                            if (value == 'delete') _deleteLeave(leave);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'edit',
                              child: Text('Edit Leave'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete Leave'),
                            ),
                          ],
                        ),
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openForm,
        icon: const Icon(Icons.add),
        label: const Text('Add Leave'),
      ),
    );
  }
}

class LeaveFormPage extends StatefulWidget {
  final Map<String, dynamic>? existingLeave;

  const LeaveFormPage({super.key, this.existingLeave});

  @override
  State<LeaveFormPage> createState() => _LeaveFormPageState();
}

class _LeaveFormPageState extends State<LeaveFormPage> {
  late final TextEditingController startDateController;
  late final TextEditingController endDateController;
  late final TextEditingController reasonController;
  bool isSaving = false;
  String? errorMessage;

  bool get isEditing => widget.existingLeave != null;

  @override
  void initState() {
    super.initState();
    final today = _formatDate(DateTime.now());
    startDateController = TextEditingController(
      text: widget.existingLeave?['start_date']?.toString() ?? today,
    );
    endDateController = TextEditingController(
      text: widget.existingLeave?['end_date']?.toString() ?? today,
    );
    reasonController = TextEditingController(
      text: widget.existingLeave?['reason']?.toString() ?? '',
    );
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate(TextEditingController controller) async {
    final initial = DateTime.tryParse(controller.text) ?? DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (selected != null) controller.text = _formatDate(selected);
  }

  Future<void> _saveLeave() async {
    if (isSaving) return;
    final startDate = DateTime.tryParse(startDateController.text.trim());
    final endDate = DateTime.tryParse(endDateController.text.trim());
    if (startDate == null || endDate == null) {
      setState(() {
        errorMessage = startDate == null
            ? 'Start date is required.'
            : 'End date is required.';
      });
      return;
    }
    if (endDate.isBefore(startDate)) {
      setState(() {
        errorMessage = 'End date must be on or after the start date.';
      });
      return;
    }
    setState(() {
      isSaving = true;
      errorMessage = null;
    });
    final body = <String, dynamic>{
      'start_date': _formatDate(startDate),
      'end_date': _formatDate(endDate),
      'reason': reasonController.text.trim(),
    };
    try {
      final existingLeave = widget.existingLeave;
      final id = existingLeave == null
          ? null
          : _requiredApiInt(existingLeave['id']);
      final response = id == null
          ? await apiClient.post('/leaves/', body: body)
          : await apiClient.patch('/leaves/$id/', body: body);
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('Save failed: ${response.statusCode}');
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isSaving = false;
        errorMessage = 'Could not save the leave record. Please try again.';
      });
    }
  }

  @override
  void dispose() {
    startDateController.dispose();
    endDateController.dispose();
    reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(isEditing ? 'Edit Leave' : 'Add Leave')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: startDateController,
            readOnly: true,
            onTap: () => _pickDate(startDateController),
            decoration: const InputDecoration(
              labelText: 'Start date',
              prefixIcon: Icon(Icons.calendar_today_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: endDateController,
            readOnly: true,
            onTap: () => _pickDate(endDateController),
            decoration: const InputDecoration(
              labelText: 'End date',
              prefixIcon: Icon(Icons.event_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: reasonController,
            minLines: 4,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Reason (optional)',
              alignLabelWithHint: true,
              prefixIcon: Icon(Icons.notes_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          if (errorMessage != null) ...[
            Text(
              errorMessage!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            onPressed: isSaving ? null : _saveLeave,
            icon: isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(isSaving ? 'Saving...' : 'Save Leave'),
          ),
        ],
      ),
    );
  }
}

class AdminDashboardPage extends StatefulWidget {
  final String role;
  final String signedInName;

  const AdminDashboardPage({
    super.key,
    required this.role,
    required this.signedInName,
  });

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  Map<String, dynamic>? dashboardSummary;
  bool isLoadingDashboard = true;
  String? dashboardError;

  String get role => widget.role;
  String get signedInName => widget.signedInName;

  bool get isGeneralManager => role == 'general_manager';
  bool get isReportMonitor => role == 'report_monitor';

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    if (mounted) {
      setState(() {
        isLoadingDashboard = true;
        dashboardError = null;
      });
    }

    try {
      final response = await apiClient.get('/dashboard/');
      if (response.statusCode != 200) {
        throw Exception('Dashboard request failed: ${response.statusCode}');
      }

      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map) {
        throw const ApiResponseFormatException();
      }

      final summary = _asApiMap(decoded);
      const requiredFields = [
        'role',
        'representatives_count',
        'doctors_count',
        'pharmacies_count',
        'monthly_reports_count',
        'due_recurring_gifts_count',
        'active_or_upcoming_leaves_count',
        'today_reports_count',
        'draft_reports_count',
        'upcoming_events_count',
        'supportive_doctors_count',
        'non_supportive_doctors_count',
        'supportive_pharmacies_count',
        'non_supportive_pharmacies_count',
      ];
      if (requiredFields.any((field) => !summary.containsKey(field))) {
        throw const ApiResponseFormatException();
      }

      if (!mounted) return;
      setState(() {
        dashboardSummary = summary;
        isLoadingDashboard = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoadingDashboard = false;
        dashboardError = 'Could not load dashboard summary.';
      });
    }
  }

  int _count(String field) {
    final value = dashboardSummary![field];
    if (value is int) return value;
    return int.tryParse('$value') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isReportMonitor ? 'Report Monitor Dashboard' : 'Admin Dashboard',
        ),
        actions: [
          if (!isReportMonitor)
            NotificationButton(role: role, signedInName: signedInName),
          IconButton(
            tooltip: 'Logout',
            onPressed: () => confirmLogout(context),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: isLoadingDashboard && dashboardSummary == null
          ? const Center(child: CircularProgressIndicator())
          : dashboardError != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(dashboardError!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loadDashboard,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadDashboard,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Icon(
                          isGeneralManager
                              ? Icons.admin_panel_settings_outlined
                              : Icons.supervisor_account_outlined,
                        ),
                      ),
                      title: Text(
                        signedInName,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        isGeneralManager
                            ? 'General Manager • Full company access'
                            : 'Manager • Showing only your representatives',
                      ),
                      trailing: Chip(
                        label: Text(
                          isGeneralManager ? 'Full View' : 'Team View',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        isGeneralManager
                            ? 'Full access: view and manage all company data and accounts.'
                            : 'Team access: view-only data for your assigned representatives.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Overview',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) => GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: constraints.maxWidth < 500 ? 1.1 : 1.35,
                      children: [
                        AdminStatisticCard(
                          title: 'Representatives',
                          value: '${_count('representatives_count')}',
                          icon: Icons.badge_outlined,
                        ),
                        AdminStatisticCard(
                          title: 'Doctors',
                          value: '${_count('doctors_count')}',
                          icon: Icons.medical_services_outlined,
                        ),
                        AdminStatisticCard(
                          title: 'Pharmacies',
                          value: '${_count('pharmacies_count')}',
                          icon: Icons.local_pharmacy_outlined,
                        ),
                        AdminStatisticCard(
                          title: 'Reports This Month',
                          value: '${_count('monthly_reports_count')}',
                          icon: Icons.description_outlined,
                        ),
                        AdminStatisticCard(
                          title: 'Due Recurring Gifts',
                          value: '${_count('due_recurring_gifts_count')}',
                          icon: Icons.card_giftcard,
                        ),
                        AdminStatisticCard(
                          title: 'Active / Upcoming Leaves',
                          value: '${_count('active_or_upcoming_leaves_count')}',
                          icon: Icons.beach_access_outlined,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Current Activity',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          _AdminMetricRow(
                            label: 'Reports Today',
                            value: _count('today_reports_count'),
                            icon: Icons.today_outlined,
                          ),
                          _AdminMetricRow(
                            label: 'Draft Reports',
                            value: _count('draft_reports_count'),
                            icon: Icons.edit_note_outlined,
                          ),
                          _AdminMetricRow(
                            label: 'Upcoming Events',
                            value: _count('upcoming_events_count'),
                            icon: Icons.event_outlined,
                          ),
                          const Divider(height: 1),
                          _AdminMetricRow(
                            label: 'Supportive / Non-supportive Doctors',
                            value: _count('supportive_doctors_count'),
                            secondaryValue: _count(
                              'non_supportive_doctors_count',
                            ),
                            icon: Icons.medical_services_outlined,
                          ),
                          _AdminMetricRow(
                            label: 'Supportive / Non-supportive Pharmacies',
                            value: _count('supportive_pharmacies_count'),
                            secondaryValue: _count(
                              'non_supportive_pharmacies_count',
                            ),
                            icon: Icons.local_pharmacy_outlined,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Management',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  AdminDashboardTile(
                    title: 'Representatives',
                    subtitle: isGeneralManager
                        ? 'View and manage all representatives'
                        : 'View representatives assigned to you',
                    icon: Icons.groups_outlined,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdminRepresentativesPage(role: role),
                        ),
                      );
                    },
                  ),
                  if (isGeneralManager)
                    AdminDashboardTile(
                      title: 'Managers & Accounts',
                      subtitle: 'Manage manager accounts and team assignments',
                      icon: Icons.manage_accounts_outlined,
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const AdminManagersPage(),
                          ),
                        );
                      },
                    ),
                  if (!isReportMonitor)
                    CustomerImportDashboardEntry(
                      role: role,
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CustomerImportPage(),
                          ),
                        );
                      },
                    ),
                  AdminDashboardTile(
                    title: 'Monthly Summary',
                    subtitle: isGeneralManager
                        ? 'View the company monthly summary'
                        : 'View your team monthly summary',
                    icon: Icons.calendar_month_outlined,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AdminMonthlySummaryPage(),
                        ),
                      );
                    },
                  ),
                  AdminDashboardTile(
                    title: 'Doctors & Pharmacies',
                    subtitle: isGeneralManager
                        ? 'View all registered doctors and pharmacies'
                        : 'View customers belonging to your team',
                    icon: Icons.local_hospital_outlined,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdminEntitiesPage(role: role),
                        ),
                      );
                    },
                  ),
                  AdminDashboardTile(
                    title: 'Recent Reports',
                    subtitle: isGeneralManager
                        ? 'Open the latest company reports'
                        : 'Open the latest reports from your team',
                    icon: Icons.assignment_outlined,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdminRecentReportsPage(role: role),
                        ),
                      );
                    },
                  ),
                  if (!isReportMonitor)
                    AdminDashboardTile(
                      title: 'All Gifts & Reminders',
                    subtitle: isGeneralManager
                        ? 'View all gifts and reminders'
                        : 'View gifts and reminders for your team',
                    icon: Icons.card_giftcard_outlined,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdminAllGiftsPage(role: role),
                        ),
                      );
                    },
                  ),
                  if (!isReportMonitor)
                    AdminDashboardTile(
                      title: 'Representative Leaves',
                    subtitle: isGeneralManager
                        ? 'View all current, upcoming and previous leaves'
                        : 'View leave records for your team',
                    icon: Icons.beach_access,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AdminLeavesPage(role: role),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
    );
  }
}

class AdminManagersPage extends StatefulWidget {
  const AdminManagersPage({super.key});

  @override
  State<AdminManagersPage> createState() => _AdminManagersPageState();
}

class _AdminManagersPageState extends State<AdminManagersPage> {
  List<Map<String, dynamic>> profiles = [];
  List<Map<String, dynamic>> representatives = [];
  String searchText = '';
  bool isLoading = true;
  String? errorMessage;

  List<Map<String, dynamic>> get managers =>
      profiles.where((item) => item['role'] == 'manager').toList();

  Map<String, dynamic>? get generalManager {
    for (final item in profiles) {
      if (item['role'] == 'general_manager') return item;
    }
    return null;
  }

  List<Map<String, dynamic>> get filteredManagers {
    final query = normalizeSmartSearch(searchText);
    if (query.isEmpty) return managers;

    return managers.where((manager) {
      return smartSearchMatches([
        manager['full_name'],
        manager['username'],
        manager['email'],
      ], query);
    }).toList();
  }

  List<Map<String, dynamic>> assignedTo(dynamic managerId) {
    return representatives
        .where((item) => _asInt(item['manager']) == _asInt(managerId))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/managers/'),
        apiClient.get('/representatives/'),
      ]);
      if (responses.any((response) => response.statusCode != 200)) {
        throw Exception();
      }
      final loadedProfiles = _decodeApiList(
        _decodeApiJson(responses[0].body),
        allowWrappedResults: true,
      );
      final loadedRepresentatives = _decodeApiList(
        _decodeApiJson(responses[1].body),
        allowWrappedResults: true,
      );
      if (!mounted) return;
      setState(() {
        profiles = loadedProfiles;
        representatives = loadedRepresentatives;
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'Could not load manager accounts.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final unassigned = representatives
        .where((item) => item['manager'] == null)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Managers & Accounts'),
        actions: [
          IconButton(
            tooltip: 'Add Manager',
            onPressed: _addManager,
            icon: const Icon(Icons.person_add_alt_1_outlined),
          ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(errorMessage!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loadData,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadData,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  if (generalManager != null)
                    Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.admin_panel_settings_outlined),
                        ),
                        title: Text(
                          _managerDisplayName(generalManager!),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '@${generalManager!['username']} • Full company access',
                        ),
                        trailing: const Chip(label: Text('Owner')),
                      ),
                    )
                  else
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(18),
                        child: Text('General Manager profile not found'),
                      ),
                    ),
                  const SizedBox(height: 16),
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search Managers',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => searchText = value),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _ManagerSummaryCard(
                          label: 'Managers',
                          value: '${managers.length}',
                          icon: Icons.supervisor_account_outlined,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _ManagerSummaryCard(
                          label: 'Unassigned Reps',
                          value: '${unassigned.length}',
                          icon: Icons.person_off_outlined,
                        ),
                      ),
                    ],
                  ),
                  if (unassigned.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Unassigned Representatives',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              unassigned
                                  .map(_representativeDisplayName)
                                  .join(', '),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    '${filteredManagers.length} Manager Accounts',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (filteredManagers.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No managers found')),
                      ),
                    ),
                  ...filteredManagers.map((manager) {
                    final assigned = assignedTo(manager['id']);
                    final isActive = manager['is_active'] == true;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        onTap: () => _openManagerDetails(manager),
                        leading: CircleAvatar(
                          child: Icon(
                            isActive
                                ? Icons.supervisor_account_outlined
                                : Icons.person_off_outlined,
                          ),
                        ),
                        title: Text(
                          _managerDisplayName(manager),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '@${manager['username']}\n'
                          '${assigned.length} representative${assigned.length == 1 ? '' : 's'}',
                        ),
                        isThreeLine: true,
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Chip(label: Text(isActive ? 'Active' : 'Disabled')),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addManager,
        icon: const Icon(Icons.add),
        label: const Text('Add Manager'),
      ),
    );
  }

  Future<void> _addManager() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const ManagerAccountFormPage(title: 'Add Manager'),
      ),
    );

    if (result != true || !mounted) return;
    await _loadData();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Manager added successfully')));
  }

  Future<void> _openManagerDetails(Map<String, dynamic> manager) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ManagerAccountDetailsPage(managerId: _asInt(manager['id'])!),
      ),
    );

    if (!mounted) return;
    await _loadData();
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'deleted'
              ? 'Manager deleted successfully'
              : 'Manager account updated successfully',
        ),
      ),
    );
  }
}

class _ManagerSummaryCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _ManagerSummaryCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Icon(icon),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(label, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class ManagerAccountDetailsPage extends StatefulWidget {
  final int managerId;
  const ManagerAccountDetailsPage({super.key, required this.managerId});

  @override
  State<ManagerAccountDetailsPage> createState() =>
      _ManagerAccountDetailsPageState();
}

class _ManagerAccountDetailsPageState extends State<ManagerAccountDetailsPage> {
  Map<String, dynamic>? manager;
  List<Map<String, dynamic>> representatives = [];
  bool loading = true;
  bool busy = false;
  String? error;
  bool changed = false;

  List<Map<String, dynamic>> get assigned => representatives
      .where((item) => _asInt(item['manager']) == widget.managerId)
      .toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/managers/${widget.managerId}/'),
        apiClient.get('/representatives/'),
      ]);
      if (responses.any((item) => item.statusCode != 200)) throw Exception();
      final profile = _decodeApiJson(responses[0].body);
      if (profile is! Map) throw const ApiResponseFormatException();
      if (!mounted) return;
      setState(() {
        manager = _asApiMap(profile);
        representatives = _decodeApiList(
          _decodeApiJson(responses[1].body),
          allowWrappedResults: true,
        );
        loading = false;
        busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loading = false;
        busy = false;
        error = 'Could not load manager account.';
      });
    }
  }

  void _close() => Navigator.pop(context, changed ? 'updated' : null);

  Future<void> _edit() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ManagerAccountFormPage(title: 'Edit Manager', manager: manager),
      ),
    );
    if (saved == true && mounted) {
      changed = true;
      await _load();
    }
  }

  Future<void> _toggle() async {
    final active = manager!['is_active'] == true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(active ? 'Disable Manager?' : 'Enable Manager?'),
        content: Text(
          active
              ? 'This manager will not be able to sign in.'
              : 'This manager will be able to sign in again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(active ? 'Disable' : 'Enable'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      final response = await apiClient.patch(
        '/managers/${widget.managerId}/',
        body: {'role': 'manager', 'is_active': !active},
      );
      if (response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not update manager status.'),
        );
      }
      changed = true;
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(active ? 'Manager disabled' : 'Manager enabled'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _exceptionMessage(e, 'Could not update manager status.'),
          ),
        ),
      );
    }
  }

  Future<void> _delete() async {
    if (assigned.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This manager has assigned representatives. Reassign or unassign '
            'them, then disable the account instead of deleting it.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Manager?'),
        content: Text(
          'Delete ${_managerDisplayName(manager!)} permanently? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      final response = await apiClient.delete('/managers/${widget.managerId}/');
      if (response.statusCode != 204 && response.statusCode != 200) {
        throw Exception(_apiErrorMessage(response.body, 'Delete failed.'));
      }
      if (mounted) {
        Navigator.pop(context, 'deleted');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_exceptionMessage(e, 'Delete failed.'))),
      );
    }
  }

  Future<void> _manageTeam() async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => _ManageManagerTeamPage(
          manager: manager!,
          representatives: representatives,
        ),
      ),
    );
    if (!mounted) return;
    await _load();
    if (!mounted || result == null) return;
    changed = true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'updated'
              ? 'Team assignments updated'
              : 'Some assignments failed. Server data was reloaded.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Manager Account'),
      leading: IconButton(
        onPressed: _close,
        icon: const Icon(Icons.arrow_back),
      ),
      actions: [
        if (manager != null)
          IconButton(
            onPressed: busy ? null : _edit,
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit Manager',
          ),
      ],
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(error!),
                const SizedBox(height: 12),
                FilledButton(onPressed: _load, child: const Text('Retry')),
              ],
            ),
          )
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  leading: CircleAvatar(
                    child: Icon(
                      manager!['is_active'] == true
                          ? Icons.supervisor_account_outlined
                          : Icons.person_off_outlined,
                    ),
                  ),
                  title: Text(
                    _managerDisplayName(manager!),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text('@${manager!['username']}'),
                  trailing: Chip(
                    label: Text(
                      manager!['is_active'] == true ? 'Active' : 'Disabled',
                    ),
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      _AdminInfoRow(
                        label: 'Email',
                        value: _displayRepresentativeValue(manager!['email']),
                      ),
                      _AdminInfoRow(
                        label: 'Phone',
                        value: _displayRepresentativeValue(manager!['phone']),
                      ),
                      _AdminInfoRow(
                        label: 'Representatives',
                        value: '${assigned.length}',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Assigned Representatives',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if (assigned.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Center(child: Text('No representatives assigned')),
                  ),
                )
              else
                ...assigned.map(
                  (rep) => Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.badge_outlined),
                      ),
                      title: Text(_representativeDisplayName(rep)),
                      subtitle: Text('@${rep['username']}'),
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: busy ? null : _manageTeam,
                icon: const Icon(Icons.groups_outlined),
                label: const Text('Manage Team'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: busy ? null : _toggle,
                icon: Icon(
                  manager!['is_active'] == true
                      ? Icons.person_off_outlined
                      : Icons.person_outline,
                ),
                label: Text(
                  manager!['is_active'] == true
                      ? 'Disable Account'
                      : 'Enable Account',
                ),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: busy ? null : _delete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete Manager'),
              ),
            ],
          ),
  );
}

class ManagerAccountFormPage extends StatefulWidget {
  final String title;
  final Map<String, dynamic>? manager;
  const ManagerAccountFormPage({super.key, required this.title, this.manager});
  @override
  State<ManagerAccountFormPage> createState() => _ManagerAccountFormPageState();
}

class _ManagerAccountFormPageState extends State<ManagerAccountFormPage> {
  final key = GlobalKey<FormState>();
  late final TextEditingController firstName,
      lastName,
      username,
      email,
      phone,
      password;
  bool active = true, saving = false;
  String? error;
  bool get editing => widget.manager != null;
  @override
  void initState() {
    super.initState();
    final m = widget.manager;
    firstName = TextEditingController(text: m?['first_name']?.toString());
    lastName = TextEditingController(text: m?['last_name']?.toString());
    username = TextEditingController(text: m?['username']?.toString());
    email = TextEditingController(text: m?['email']?.toString());
    phone = TextEditingController(text: m?['phone']?.toString());
    password = TextEditingController();
    active = m?['is_active'] != false;
  }

  @override
  void dispose() {
    firstName.dispose();
    lastName.dispose();
    username.dispose();
    email.dispose();
    phone.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!key.currentState!.validate() || saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    final body = <String, dynamic>{
      'first_name': firstName.text.trim(),
      'last_name': lastName.text.trim(),
      'username': username.text.trim(),
      'email': email.text.trim(),
      'phone': phone.text.trim(),
      'role': 'manager',
      'is_active': active,
    };
    if (password.text.isNotEmpty) body['password'] = password.text;
    try {
      final response = editing
          ? await apiClient.patch(
              '/managers/${widget.manager!['id']}/',
              body: body,
            )
          : await apiClient.post('/managers/', body: body);
      if (response.statusCode != (editing ? 200 : 201)) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not save manager.'),
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = _exceptionMessage(e, 'Could not save manager.');
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool obscure = false,
    bool optional = false,
  }) => TextFormField(
    controller: controller,
    obscureText: obscure,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
    validator: (value) {
      if (!optional && (value == null || value.trim().isEmpty)) {
        return '$label is required';
      }
      if (obscure && value != null && value.isNotEmpty && value.length < 6) {
        return 'Password must contain at least 6 characters';
      }
      return null;
    },
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Form(
      key: key,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field(firstName, 'First name'),
          const SizedBox(height: 16),
          _field(lastName, 'Last name'),
          const SizedBox(height: 16),
          _field(username, 'Username'),
          const SizedBox(height: 16),
          _field(
            password,
            editing ? 'New password (optional)' : 'Password',
            obscure: true,
            optional: editing,
          ),
          const SizedBox(height: 16),
          _field(email, 'Email (optional)', optional: true),
          const SizedBox(height: 16),
          _field(phone, 'Phone'),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Account Active'),
            subtitle: const Text('Disabled accounts cannot sign in'),
            value: active,
            onChanged: saving
                ? null
                : (value) => setState(() => active = value),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: saving ? null : _save,
            icon: saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(saving ? 'Saving...' : widget.title),
          ),
        ],
      ),
    ),
  );
}

class _ManageManagerTeamPage extends StatefulWidget {
  final Map<String, dynamic> manager;
  final List<Map<String, dynamic>> representatives;
  const _ManageManagerTeamPage({
    required this.manager,
    required this.representatives,
  });
  @override
  State<_ManageManagerTeamPage> createState() => _ManageManagerTeamPageState();
}

class _ManageManagerTeamPageState extends State<_ManageManagerTeamPage> {
  late final Map<int, int?> original, current;
  bool saving = false;
  int get managerId => _asInt(widget.manager['id'])!;
  @override
  void initState() {
    super.initState();
    original = {
      for (final rep in widget.representatives)
        _asInt(rep['id'])!: _asInt(rep['manager']),
    };
    current = Map.of(original);
  }

  Future<void> _save() async {
    final changed = current.entries
        .where((e) => e.value != original[e.key])
        .toList();
    if (changed.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() => saving = true);
    int failed = 0;
    for (final e in changed) {
      try {
        final response = await apiClient.patch(
          '/representatives/${e.key}/',
          body: {'manager': e.value},
        );
        if (response.statusCode != 200) failed++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    Navigator.pop(context, failed == 0 ? 'updated' : 'partial');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Manage ${_managerDisplayName(widget.manager)} Team'),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Selecting a representative assigned elsewhere will reassign them to this manager.',
        ),
        const SizedBox(height: 12),
        ...widget.representatives.map((rep) {
          final id = _asInt(rep['id'])!;
          final assigned = current[id] == managerId;
          final currentName = rep['manager_name']?.toString();
          return CheckboxListTile(
            value: assigned,
            onChanged: saving
                ? null
                : (value) => setState(() {
                    current[id] = value == true
                        ? managerId
                        : original[id] == managerId
                        ? null
                        : original[id];
                  }),
            title: Text(_representativeDisplayName(rep)),
            subtitle: Text(
              currentName == null || currentName.isEmpty
                  ? 'Currently unassigned'
                  : 'Currently assigned to $currentName',
            ),
          );
        }),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: saving ? null : _save,
          icon: saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: Text(saving ? 'Saving...' : 'Save Assignments'),
        ),
      ],
    ),
  );
}

String _managerDisplayName(Map<String, dynamic> item) {
  final name = item['full_name']?.toString().trim() ?? '';
  return name.isEmpty ? item['username']?.toString() ?? 'Manager' : name;
}

String representativeSelectionLabel(Map<String, dynamic> item) {
  final unread = _asInt(item['unread_report_count']) ?? 0;
  return '${_representativeDisplayName(item)} · $unread unread';
}

String _representativeDisplayName(Map<String, dynamic> item) {
  final name = item['full_name']?.toString().trim() ?? '';
  return name.isEmpty ? item['username']?.toString() ?? 'Representative' : name;
}

class _AdminMetricRow extends StatelessWidget {
  final String label;
  final int value;
  final int? secondaryValue;
  final IconData icon;

  const _AdminMetricRow({
    required this.label,
    required this.value,
    this.secondaryValue,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(label),
      trailing: Text(
        secondaryValue == null ? '$value' : '$value / $secondaryValue',
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
    );
  }
}

class AdminStatisticCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;

  const AdminStatisticCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 30, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Flexible(
              child: Text(
                title,
                textAlign: TextAlign.center,
                softWrap: true,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminDashboardTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  const AdminDashboardTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(child: Icon(icon)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      ),
    );
  }
}

String _displayRepresentativeValue(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? 'Not provided' : text;
}

String _apiErrorMessage(String responseBody, String fallback) {
  try {
    final decoded = jsonDecode(responseBody);
    if (decoded is Map) {
      final messages = <String>[];
      decoded.forEach((key, value) {
        final label = key == 'non_field_errors' || key == 'detail'
            ? ''
            : '$key: ';
        if (value is List) {
          messages.add('$label${value.join(' ')}');
        } else {
          messages.add('$label$value');
        }
      });
      if (messages.isNotEmpty) return messages.join('\n');
    }
  } catch (_) {}
  return fallback;
}

String _exceptionMessage(Object error, String fallback) {
  if (error is ApiResponseFormatException ||
      error is FormatException ||
      error is TypeError) {
    return ApiResponseFormatException.message;
  }
  final text = error.toString().replaceFirst('Exception: ', '').trim();
  return text.isEmpty ? fallback : text;
}

class AdminRepresentativesPage extends StatefulWidget {
  final String role;

  const AdminRepresentativesPage({super.key, required this.role});

  @override
  State<AdminRepresentativesPage> createState() =>
      _AdminRepresentativesPageState();
}

class _AdminRepresentativesPageState extends State<AdminRepresentativesPage> {
  List<Map<String, dynamic>> representatives = [];
  String searchText = '';
  bool isLoading = true;
  String? errorMessage;

  bool get canManageRepresentatives => widget.role == 'general_manager';

  @override
  void initState() {
    super.initState();
    _loadRepresentatives();
  }

  Future<void> _loadRepresentatives() async {
    if (mounted) {
      setState(() {
        isLoading = true;
        errorMessage = null;
      });
    }

    try {
      final response = await apiClient.get('/representatives/');
      if (response.statusCode != 200) {
        throw Exception();
      }
      final items = _decodeApiList(
        _decodeApiJson(response.body),
        allowWrappedResults: true,
      );
      if (!mounted) return;
      setState(() {
        representatives = items;
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'Could not load representatives.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = normalizeSmartSearch(searchText);

    final filteredRepresentatives = representatives.where((representative) {
      final searchable = [
        representative['full_name'],
        representative['username'],
        representative['area_name'],
        representative['manager_name'],
        representative['phone'],
      ].map((value) => value?.toString().toLowerCase() ?? '').join(' ');
      return searchable.contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Representatives'),
        actions: [
          if (canManageRepresentatives)
            IconButton(
              tooltip: 'Add Representative',
              onPressed: _addRepresentative,
              icon: const Icon(Icons.person_add_outlined),
            ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(errorMessage!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loadRepresentatives,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadRepresentatives,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search Representative',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) {
                      setState(() {
                        searchText = value;
                      });
                    },
                  ),

                  const SizedBox(height: 20),

                  Text(
                    '${filteredRepresentatives.length} Representatives',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 12),

                  if (filteredRepresentatives.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No representatives found')),
                      ),
                    ),

                  ...filteredRepresentatives.map(
                    (representative) => RepresentativePerformanceCard(
                      representative: representative,
                      onTap: () => _openRepresentativeDetails(representative),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Future<void> _openRepresentativeDetails(
    Map<String, dynamic> representative,
  ) async {
    final representativeId = _asInt(representative['id']);
    if (representativeId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid representative data.')),
      );
      return;
    }
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminRepresentativeDetailsPage(
          representativeId: representativeId,
          canEdit: canManageRepresentatives,
        ),
      ),
    );

    if (!mounted) return;
    await _loadRepresentatives();
    if (!mounted) return;
    if (result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'deleted'
              ? 'Representative deleted successfully'
              : 'Representative updated successfully',
        ),
      ),
    );
  }

  Future<void> _addRepresentative() async {
    final wasCreated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AddAdminRepresentativePage()),
    );

    if (wasCreated != true || !mounted) return;
    await _loadRepresentatives();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Representative added successfully')),
    );
  }
}

class AddAdminRepresentativePage extends StatelessWidget {
  const AddAdminRepresentativePage({super.key});

  @override
  Widget build(BuildContext context) => const _AdminRepresentativeFormPage();
}

class AdminRepresentativeDetailsPage extends StatefulWidget {
  final int representativeId;
  final bool canEdit;

  const AdminRepresentativeDetailsPage({
    super.key,
    required this.representativeId,
    this.canEdit = true,
  });

  @override
  State<AdminRepresentativeDetailsPage> createState() =>
      _AdminRepresentativeDetailsPageState();
}

class _AdminRepresentativeDetailsPageState
    extends State<AdminRepresentativeDetailsPage> {
  Map<String, dynamic>? representative;
  bool isLoading = true;
  bool isDeleting = false;
  String? errorMessage;
  bool wasUpdated = false;

  @override
  void initState() {
    super.initState();

    _loadRepresentative();
  }

  Future<void> _loadRepresentative() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final response = await apiClient.get(
        '/representatives/${widget.representativeId}/',
      );
      if (response.statusCode != 200) throw Exception();
      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map) throw const ApiResponseFormatException();
      if (!mounted) return;
      setState(() {
        representative = _asApiMap(decoded);
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'Could not load representative details.';
      });
    }
  }

  void _closePage() {
    if (wasUpdated) {
      Navigator.pop(context, 'updated');
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _editRepresentative() async {
    final wasSaved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => EditAdminRepresentativePage(
          representative: Map<String, dynamic>.from(representative!),
        ),
      ),
    );

    if (wasSaved != true || !mounted) return;
    wasUpdated = true;
    await _loadRepresentative();
  }

  Future<void> _deleteRepresentative() async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Representative?'),
          content: Text(
            'Are you sure you want to delete '
            '"${representative!['full_name']}"? '
            'This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) {
      return;
    }

    setState(() => isDeleting = true);
    try {
      final response = await apiClient.delete(
        '/representatives/${widget.representativeId}/',
      );
      if (response.statusCode != 204 && response.statusCode != 200) {
        throw Exception(_apiErrorMessage(response.body, 'Delete failed.'));
      }
      if (!mounted) return;
      wasUpdated = false;
      Navigator.pop(context, 'deleted');
    } catch (error) {
      if (!mounted) return;
      setState(() => isDeleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_exceptionMessage(error, 'Delete failed.'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }

        _closePage();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Representative Details'),
          leading: IconButton(
            onPressed: _closePage,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            if (widget.canEdit && representative != null)
              IconButton(
                tooltip: 'Edit Representative',
                onPressed: isDeleting ? null : _editRepresentative,
                icon: const Icon(Icons.edit_outlined),
              ),
            if (widget.canEdit && representative != null)
              IconButton(
                tooltip: 'Delete Representative',
                onPressed: isDeleting ? null : _deleteRepresentative,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        body: isLoading
            ? const Center(child: CircularProgressIndicator())
            : errorMessage != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(errorMessage!),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _loadRepresentative,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  CircleAvatar(
                    radius: 42,
                    child: Text(
                      _initials(representative!['full_name']?.toString() ?? ''),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  Text(
                    representative!['full_name']?.toString() ?? '',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 24),

                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _RepresentativeInfoRow(
                            label: 'Username',
                            value:
                                representative!['username']
                                        ?.toString()
                                        .isNotEmpty ==
                                    true
                                ? representative!['username'].toString()
                                : 'Not provided',
                          ),
                          const Divider(),
                          _RepresentativeInfoRow(
                            label: 'Email',
                            value: _displayRepresentativeValue(
                              representative!['email'],
                            ),
                          ),
                          const Divider(),
                          _RepresentativeInfoRow(
                            label: 'Phone',
                            value: _displayRepresentativeValue(
                              representative!['phone'],
                            ),
                          ),
                          const Divider(),
                          _RepresentativeInfoRow(
                            label: 'Assigned area',
                            value: _displayRepresentativeValue(
                              representative!['area_name'],
                            ),
                          ),
                          const Divider(),
                          _RepresentativeInfoRow(
                            label: 'Manager',
                            value: _displayRepresentativeValue(
                              representative!['manager_name'],
                            ),
                          ),
                          const Divider(),
                          _RepresentativeInfoRow(
                            label: 'Status',
                            value: representative!['is_active'] == true
                                ? 'Active'
                                : 'Disabled',
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();

    if (parts.isEmpty) {
      return '?';
    }

    if (parts.length == 1) {
      return parts.first[0].toUpperCase();
    }

    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }
}

class _RepresentativeInfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _RepresentativeInfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(flex: 3, child: Text(value, textAlign: TextAlign.end)),
      ],
    );
  }
}

class EditAdminRepresentativePage extends StatelessWidget {
  final Map<String, dynamic> representative;

  const EditAdminRepresentativePage({super.key, required this.representative});

  @override
  Widget build(BuildContext context) =>
      _AdminRepresentativeFormPage(representative: representative);
}

class _AdminRepresentativeFormPage extends StatefulWidget {
  final Map<String, dynamic>? representative;

  const _AdminRepresentativeFormPage({this.representative});

  @override
  State<_AdminRepresentativeFormPage> createState() =>
      _AdminRepresentativeFormPageState();
}

class _AdminRepresentativeFormPageState
    extends State<_AdminRepresentativeFormPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController firstNameController;
  late final TextEditingController lastNameController;
  late final TextEditingController usernameController;
  late final TextEditingController passwordController;
  late final TextEditingController emailController;
  late final TextEditingController phoneController;
  late final TextEditingController areaController;
  List<Map<String, dynamic>> managers = [];
  int? selectedManagerId;
  bool isActive = true;
  bool isLoadingOptions = true;
  bool isSaving = false;
  String? optionsError;
  String? saveError;

  bool get isEditing => widget.representative != null;

  @override
  void initState() {
    super.initState();

    final representative = widget.representative;
    firstNameController = TextEditingController(
      text: representative?['first_name']?.toString() ?? '',
    );
    lastNameController = TextEditingController(
      text: representative?['last_name']?.toString() ?? '',
    );
    usernameController = TextEditingController(
      text: representative?['username']?.toString() ?? '',
    );
    passwordController = TextEditingController();
    emailController = TextEditingController(
      text: representative?['email']?.toString() ?? '',
    );
    phoneController = TextEditingController(
      text: representative?['phone']?.toString() ?? '',
    );
    areaController = TextEditingController(
      text: representative?['area_name']?.toString() ?? '',
    );
    selectedManagerId = _asInt(representative?['manager']);
    isActive = representative?['is_active'] != false;
    _loadOptions();
  }

  @override
  void dispose() {
    firstNameController.dispose();
    lastNameController.dispose();
    usernameController.dispose();
    passwordController.dispose();
    emailController.dispose();
    phoneController.dispose();
    areaController.dispose();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() {
      isLoadingOptions = true;
      optionsError = null;
    });
    try {
      final responses = await Future.wait([apiClient.get('/managers/')]);
      if (responses.any((response) => response.statusCode != 200)) {
        throw Exception();
      }
      final managerItems = _decodeApiList(
        _decodeApiJson(responses[0].body),
        allowWrappedResults: true,
      ).where((manager) => manager['role'] == 'manager').toList();
      if (!mounted) return;
      setState(() {
        managers = managerItems;
        isLoadingOptions = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoadingOptions = false;
        optionsError = 'Could not load managers.';
      });
    }
  }

  Future<void> _save() async {
    if (!formKey.currentState!.validate() || isSaving) return;
    setState(() {
      isSaving = true;
      saveError = null;
    });
    final body = <String, dynamic>{
      'first_name': firstNameController.text.trim(),
      'last_name': lastNameController.text.trim(),
      'username': usernameController.text.trim(),
      'email': emailController.text.trim(),
      'phone': phoneController.text.trim(),
      'manager': selectedManagerId,
      'area_name': areaController.text.trim(),
      'is_active': isActive,
    };
    if (passwordController.text.isNotEmpty) {
      body['password'] = passwordController.text;
    }

    try {
      final response = isEditing
          ? await apiClient.patch(
              '/representatives/${widget.representative!['id']}/',
              body: body,
            )
          : await apiClient.post('/representatives/', body: body);
      final expectedStatus = isEditing ? 200 : 201;
      if (response.statusCode != expectedStatus) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not save representative.'),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        isSaving = false;
        saveError = _exceptionMessage(error, 'Could not save representative.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Representative' : 'Add Representative'),
      ),
      body: isLoadingOptions
          ? const Center(child: CircularProgressIndicator())
          : optionsError != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(optionsError!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loadOptions,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : Form(
              key: formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextFormField(
                    controller: firstNameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'First name',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'First name is required';
                      }

                      return null;
                    },
                  ),

                  const SizedBox(height: 16),

                  TextFormField(
                    controller: lastNameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Last name',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Last name is required'
                        : null,
                  ),

                  const SizedBox(height: 16),

                  TextFormField(
                    controller: usernameController,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      prefixIcon: Icon(Icons.account_circle_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Username is required';
                      }

                      return null;
                    },
                  ),

                  const SizedBox(height: 16),
                  TextFormField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: isEditing
                          ? 'New password (optional)'
                          : 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      if (!isEditing && (value == null || value.isEmpty)) {
                        return 'Password is required';
                      }
                      if (value != null &&
                          value.isNotEmpty &&
                          value.length < 6) {
                        return 'Password must be at least 6 characters';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email (optional)',
                      prefixIcon: Icon(Icons.email_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Phone number',
                      prefixIcon: Icon(Icons.phone_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Phone number is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue:
                        managers.any(
                          (manager) =>
                              _asInt(manager['id']) == selectedManagerId,
                        )
                        ? selectedManagerId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Manager (optional)',
                      prefixIcon: Icon(Icons.supervisor_account_outlined),
                      border: OutlineInputBorder(),
                    ),
                    items: managers
                        .map(
                          (manager) => DropdownMenuItem<int>(
                            value: _asInt(manager['id']),
                            child: Text(
                              manager['full_name']
                                          ?.toString()
                                          .trim()
                                          .isNotEmpty ==
                                      true
                                  ? manager['full_name'].toString()
                                  : manager['username']?.toString() ?? '',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => selectedManagerId = value,
                    validator: (_) => null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: areaController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Assigned area',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Area is required'
                        : null,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active account'),
                    subtitle: const Text(
                      'Disabled representatives cannot sign in',
                    ),
                    value: isActive,
                    onChanged: isSaving
                        ? null
                        : (value) => setState(() => isActive = value),
                  ),
                  if (saveError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      saveError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: isSaving ? null : _save,
                    icon: isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(isSaving ? 'Saving...' : 'Save Representative'),
                  ),
                ],
              ),
            ),
    );
  }
}

class RepresentativePerformanceCard extends StatelessWidget {
  final Map<String, dynamic> representative;
  final VoidCallback? onTap;

  const RepresentativePerformanceCard({
    super.key,
    required this.representative,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const CircleAvatar(child: Icon(Icons.person)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      representative['full_name']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('@${representative['username'] ?? ''}'),
                    const SizedBox(height: 4),
                    Text(
                      [
                            representative['area_name'],
                            representative['manager_name'],
                          ]
                          .where(
                            (value) =>
                                value != null && value.toString().isNotEmpty,
                          )
                          .join(' • '),
                    ),
                    const SizedBox(height: 6),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        representative['is_active'] == true
                            ? 'Active'
                            : 'Disabled',
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdminInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onTap;

  const _AdminInfoRow({required this.label, required this.value, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: onTap,
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: onTap == null
                      ? null
                      : Theme.of(context).colorScheme.primary,
                  decoration: onTap == null ? null : TextDecoration.underline,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final _managementReportRevision = ValueNotifier<int>(0);

class AdminRecentReportsPage extends StatefulWidget {
  const AdminRecentReportsPage({super.key, this.role = 'manager'});

  final String role;

  @override
  State<AdminRecentReportsPage> createState() => _AdminRecentReportsPageState();
}

class _AdminRecentReportsPageState extends State<AdminRecentReportsPage> {
  List<Map<String, dynamic>> reports = [];
  List<Map<String, dynamic>> representatives = [];
  bool isLoading = true;
  String? errorMessage;
  String selectedType = 'All';
  String selectedView = 'recent';
  String? selectedGovernorate;
  String selectedClassification = 'All';
  List<Map<String, dynamic>> governorates = [];
  int? unreadCount;
  int? totalCount;
  int? bookmarkedCount;
  int? selectedRepresentativeId;
  String searchText = '';
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  bool selectionMode = false;
  final Set<int> selectedReportIds = <int>{};
  bool isBulkStateInFlight = false;
  Timer? _searchDebounce;
  Timer? _reportRefreshTimer;
  static const _pageSize = 25;
  int reportsPage = 1;
  bool hasMoreReports = true;
  bool loadingMoreReports = false;
  final ReportRequestGate _reportsRequestGate = ReportRequestGate();
  String? _lastReportQuerySignature;
  String? _counterQuerySignature;
  final ScrollController _reportsScrollController = ScrollController();
  final ReportStateMergeStore _reportStateStore = ReportStateMergeStore();
  final GlobalKey _reportsListKey = GlobalKey();
  final Map<int, GlobalKey> _reportKeys = <int, GlobalKey>{};
  final Set<int> _pendingNewReportIds = <int>{};

  @override
  void initState() {
    super.initState();
    _managementReportRevision.addListener(_managementReportsChanged);
    _loadReports();
    _reportRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted ||
          isLoading ||
          loadingMoreReports ||
          isBulkStateInFlight ||
          (_searchDebounce?.isActive ?? false)) {
        return;
      }
      _loadReports(background: true);
    });
  }

  void _managementReportsChanged() {
    // Invalidate in-flight snapshots before fetching this viewer's new counters.
    _reportsRequestGate.begin();
    unawaited(_loadReports());
  }

  Future<void> _loadReports({
    bool reset = true,
    bool background = false,
    bool scrollToTop = false,
  }) async {
    if (background) {
      await _refreshReportsInBackground();
      return;
    }
    if (!reset &&
        (isLoading ||
            loadingMoreReports ||
            !hasMoreReports ||
            (_searchDebounce?.isActive ?? false))) {
      return;
    }
    final requestStateVersion = _reportStateStore.captureVersion();
    final querySignature = _reportQuery(includePaging: false);
    final sameSignature = _lastReportQuerySignature == querySignature;
    final generation = _reportsRequestGate.begin(querySignature);
    final requestPage = reset ? 1 : reportsPage;
    if (reset) {
      reportsPage = 1;
      hasMoreReports = true;
      if (mounted) {
        setState(() {
          isLoading = true;
          errorMessage = null;
          if (!sameSignature) {
            reports = [];
            _resetReportSelection();
            _reportStateStore.rows.clear();
            _counterQuerySignature = null;
            _pendingNewReportIds.clear();
          }
        });
      }
    } else {
      if (mounted) setState(() => loadingMoreReports = true);
    }
    try {
      final reportPath = '/reports/?${_reportQuery(page: requestPage)}';
      final responses = await Future.wait([
        apiClient.get(reportPath),
        _loadReportReferenceData(),
      ]);
      final reportResponse = responses[0] as http.Response;
      if (reportResponse.statusCode != 200) throw Exception();
      final page = decodeApiPage(reportResponse.body);
      final loadedReports = _validatedReportItems(page.items);
      if (!_reportsRequestGate.isCurrent(generation, querySignature) ||
          querySignature != _reportQuery(includePaging: false)) {
        return;
      }
      final reference = responses[1] as Map<String, dynamic>;
      final loadedRepresentatives =
          reference['representatives'] as List<Map<String, dynamic>>;
      Map<String, dynamic> metadata;
      if (page.hasServerCounters) {
        metadata = {
          'total_count': page.filteredTotal ?? page.total,
          'unread_count': page.viewerUnreadCount,
          'bookmarked_count': page.bookmarkedCount,
          'governorates': page.governorates,
        };
      } else {
        metadata = await _loadLegacyReportMetadata(querySignature);
      }
      if (!_reportsRequestGate.isCurrent(generation, querySignature) ||
          querySignature != _reportQuery(includePaging: false)) {
        return;
      }
      final loadedGovernorates = _decodeApiList(metadata['governorates']);
      final loadedTotalCount = _asInt(metadata['total_count']);
      if (!mounted) return;
      final stateChangedWhileLoading =
          _reportStateStore.captureVersion() != requestStateVersion;
      if (stateChangedWhileLoading) {
        // Do not expose a newer list with counters from a response that may
        // predate a viewer-specific read/bookmark change. Retry the complete
        // list-plus-metadata cycle instead.
        if (mounted && _reportsRequestGate.isCurrent(generation)) {
          unawaited(_loadReports(reset: reset));
        }
        return;
      }
      setState(() {
        reports = _reportStateStore.mergePage(
          loadedReports,
          reset: reset,
          requestVersion: requestStateVersion,
        );
        selectedReportIds.removeWhere(
          (id) => !reports.any((report) => _asInt(report['id']) == id),
        );
        hasMoreReports = page.hasMore;
        if (reset) {
          reportsPage = page.hasMore ? 2 : 1;
        } else if (page.hasMore) {
          reportsPage += 1;
        }
        representatives = loadedRepresentatives;
        governorates = loadedGovernorates;
        final loadedUnreadCount = _asInt(metadata['unread_count']);
        final loadedBookmarkedCount = _asInt(metadata['bookmarked_count']);
        if (loadedUnreadCount != null) unreadCount = loadedUnreadCount;
        if (loadedTotalCount != null) totalCount = loadedTotalCount;
        if (loadedBookmarkedCount != null) {
          bookmarkedCount = loadedBookmarkedCount;
        }
        isLoading = false;
        loadingMoreReports = false;
        _lastReportQuerySignature = querySignature;
        _counterQuerySignature = querySignature;
        errorMessage = null;
      });
      if (scrollToTop) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _reportsScrollController.hasClients) {
            _reportsScrollController.jumpTo(0);
          }
        });
      }
    } catch (_) {
      if (!mounted || !_reportsRequestGate.isCurrent(generation)) return;
      setState(() {
        isLoading = false;
        loadingMoreReports = false;
        errorMessage = 'Could not load reports.';
      });
    }
  }

  List<Map<String, dynamic>> _validatedReportItems(
    Iterable<Map<String, dynamic>> items,
  ) {
    return items.where((row) {
      final id = _asInt(row['id']);
      final isDraft = row['is_draft'];
      final customerType = row['customer_type'];
      if (id == null || isDraft is! bool) {
        throw const ApiResponseFormatException();
      }
      if (customerType != null &&
          customerType != 'doctor' &&
          customerType != 'pharmacy') {
        throw const ApiResponseFormatException();
      }
      return !isDraft;
    }).toList();
  }

  Future<void> _refreshReportsInBackground() async {
    if (!mounted ||
        isLoading ||
        loadingMoreReports ||
        isBulkStateInFlight ||
        (_searchDebounce?.isActive ?? false)) {
      return;
    }
    final requestStateVersion = _reportStateStore.captureVersion();
    final querySignature = _reportQuery(includePaging: false);
    final generation = _reportsRequestGate.begin(querySignature);
    final anchor = _captureReportScrollAnchor();
    try {
      final responses = await Future.wait([
        apiClient.get('/reports/?${_reportQuery(page: 1)}'),
        _loadReportReferenceData(),
      ]);
      final reportResponse = responses[0] as http.Response;
      if (reportResponse.statusCode != 200) throw Exception();
      final page = decodeApiPage(reportResponse.body);
      final loadedReports = _validatedReportItems(page.items);
      if (!_reportsRequestGate.isCurrent(generation, querySignature) ||
          querySignature != _reportQuery(includePaging: false)) {
        return;
      }
      final reference = responses[1] as Map<String, dynamic>;
      final loadedRepresentatives =
          reference['representatives'] as List<Map<String, dynamic>>;
      Map<String, dynamic> metadata;
      if (page.hasServerCounters) {
        metadata = {
          'total_count': page.filteredTotal ?? page.total,
          'unread_count': page.viewerUnreadCount,
          'bookmarked_count': page.bookmarkedCount,
          'governorates': page.governorates,
        };
      } else {
        metadata = await _loadLegacyReportMetadata(querySignature);
      }
      if (!_reportsRequestGate.isCurrent(generation, querySignature) ||
          querySignature != _reportQuery(includePaging: false)) {
        return;
      }
      final loadedGovernorates = _decodeApiList(metadata['governorates']);
      final loadedTotalCount = _asInt(metadata['total_count']);
      if (!mounted) return;
      if (_reportStateStore.captureVersion() != requestStateVersion) {
        if (_reportsRequestGate.isCurrent(generation)) {
          unawaited(_refreshReportsInBackground());
        }
        return;
      }

      final loadedIds = loadedReports
          .map((report) => _asInt(report['id']))
          .whereType<int>()
          .toSet();
      final existingIds = reports
          .map((report) => _asInt(report['id']))
          .whereType<int>()
          .toSet();
      final newIds = loadedIds.difference(existingIds);
      final completeResult = !page.hasServerCounters || !page.hasMore;
      setState(() {
        _reportStateStore.reconcileVisiblePage(
          loadedReports,
          requestVersion: requestStateVersion,
          complete: completeResult,
        );
        reports = _reportStateStore.rows;
        selectedReportIds.removeWhere(
          (id) => !reports.any((report) => _asInt(report['id']) == id),
        );
        _pendingNewReportIds.addAll(newIds);
        _reportKeys.removeWhere(
          (id, _) => !reports.any((report) => _asInt(report['id']) == id),
        );
        representatives = loadedRepresentatives;
        governorates = loadedGovernorates;
        final loadedUnreadCount = _asInt(metadata['unread_count']);
        final loadedBookmarkedCount = _asInt(metadata['bookmarked_count']);
        if (loadedUnreadCount != null) unreadCount = loadedUnreadCount;
        if (loadedTotalCount != null) totalCount = loadedTotalCount;
        if (loadedBookmarkedCount != null) {
          bookmarkedCount = loadedBookmarkedCount;
        }
        _lastReportQuerySignature = querySignature;
        _counterQuerySignature = querySignature;
        errorMessage = null;
      });
      _restoreReportScrollAnchor(anchor);
    } catch (_) {
      // Polling is best-effort; preserve the current list and viewport on error.
    }
  }

  Future<void> _loadLatestReports() async {
    if (_pendingNewReportIds.isEmpty) return;
    setState(() => _pendingNewReportIds.clear());
    await _loadReports(scrollToTop: true);
  }

  GlobalKey _reportKeyFor(int id) =>
      _reportKeys.putIfAbsent(id, () => GlobalKey());

  _ReportScrollAnchor? _captureReportScrollAnchor() {
    if (!_reportsScrollController.hasClients) return null;
    final listBox = _reportsListKey.currentContext?.findRenderObject();
    if (listBox is! RenderBox) return null;
    final listTop = listBox.localToGlobal(Offset.zero).dy;
    final listBottom = listTop + listBox.size.height;
    for (final report in reports) {
      final id = _asInt(report['id']);
      final key = id == null ? null : _reportKeys[id];
      final box = key?.currentContext?.findRenderObject();
      if (id == null || box is! RenderBox) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      if (bottom > listTop && top < listBottom) {
        return _ReportScrollAnchor(id: id, globalTop: top);
      }
    }
    return null;
  }

  void _restoreReportScrollAnchor(_ReportScrollAnchor? anchor) {
    if (anchor == null) return;
    void restoreAfterLayout(bool retry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_reportsScrollController.hasClients) return;
        final box = _reportKeys[anchor.id]?.currentContext?.findRenderObject();
        if (box is! RenderBox) return;
        final delta = box.localToGlobal(Offset.zero).dy - anchor.globalTop;
        if (delta.abs() < 0.5) return;
        final position = _reportsScrollController.position;
        final target = (position.pixels + delta)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble();
        if ((target - position.pixels).abs() >= 0.5) {
          position.jumpTo(target);
        }
        if (retry) restoreAfterLayout(false);
      });
    }

    restoreAfterLayout(true);
  }

  void _resetReportsViewport() {
    if (_reportsScrollController.hasClients) {
      _reportsScrollController.jumpTo(0);
    }
  }

  Future<void> _loadMoreReports() => _loadReports(reset: false);

  List<Map<String, dynamic>> get filteredReports {
    return reports.where((report) {
      final matchesType =
          selectedType == 'All' ||
          (selectedType == 'Doctor'
              ? report['customer_type'] == 'doctor'
              : report['customer_type'] == 'pharmacy');
      final matchesClassification =
          selectedClassification == 'All' ||
          report['customer_rating']?.toString() == selectedClassification;
      final matchesRepresentative =
          selectedRepresentativeId == null ||
          _asInt(
                report['report_owner_representative'] ??
                    report['representative'],
              ) ==
              selectedRepresentativeId;
      return matchesType && matchesClassification && matchesRepresentative;
    }).toList();
  }

  @override
  void dispose() {
    _managementReportRevision.removeListener(_managementReportsChanged);
    _searchDebounce?.cancel();
    _reportRefreshTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _reportsScrollController.dispose();
    super.dispose();
  }

  String _reportQuery({int? page, bool includePaging = true}) {
    final query = <String>['view=$selectedView'];
    if (selectedGovernorate != null) {
      query.add(
        'governorate=${Uri.encodeQueryComponent(selectedGovernorate!)}',
      );
    }
    if (selectedRepresentativeId != null) {
      query.add('representative=$selectedRepresentativeId');
    }
    if (selectedType != 'All')
      query.add('customer_type=${selectedType.toLowerCase()}');
    if (selectedClassification != 'All') {
      query.add(
        'classification=${Uri.encodeQueryComponent(selectedClassification)}',
      );
    }
    if (searchText.trim().isNotEmpty) {
      query.add('search=${Uri.encodeQueryComponent(searchText.trim())}');
    }
    if (includePaging) {
      query.add('page=${page ?? reportsPage}');
      query.add('page_size=$_pageSize');
    }
    return query.join('&');
  }

  Future<Map<String, dynamic>> _loadReportReferenceData() async {
    final referenceQuery = <String>['view=$selectedView'];
    if (selectedGovernorate != null) {
      referenceQuery.add(
        'governorate=${Uri.encodeQueryComponent(selectedGovernorate!)}',
      );
    }
    if (selectedType != 'All') {
      referenceQuery.add('customer_type=${selectedType.toLowerCase()}');
    }
    if (selectedClassification != 'All') {
      referenceQuery.add(
        'classification=${Uri.encodeQueryComponent(selectedClassification)}',
      );
    }
    final response = await apiClient.get(
      '/representatives/?${referenceQuery.join('&')}',
    );
    if (response.statusCode != 200) throw Exception();
    return {
      'representatives': _decodeApiList(
        _decodeApiJson(response.body),
        allowWrappedResults: true,
      ),
    };
  }

  Future<Map<String, dynamic>> _loadLegacyReportMetadata(String query) async {
    final response = await apiClient.get('/reports/metadata/?$query');
    if (response.statusCode != 200) throw Exception();
    return _asApiMap(_decodeApiJson(response.body));
  }

  List<Map<String, dynamic>> get visibleRepresentatives {
    final visible = selectedGovernorate == null
        ? List<Map<String, dynamic>>.of(representatives)
        : representatives
              .where(
                (row) => row['governorate']?.toString() == selectedGovernorate,
              )
              .toList();
    if (selectedRepresentativeId != null &&
        !visible.any((row) => _asInt(row['id']) == selectedRepresentativeId)) {
      visible.addAll(
        representatives.where(
          (row) => _asInt(row['id']) == selectedRepresentativeId,
        ),
      );
    }
    return visible;
  }

  bool get _canManageReportReads =>
      widget.role == 'manager' || widget.role == 'general_manager';

  void _resetReportSelection() {
    selectionMode = false;
    selectedReportIds.clear();
  }

  void _applyExternalReportReadState(ReportReadStateChange change) {
    final reportId = change.reportId;
    final isRead = change.isRead;
    Map<String, dynamic>? report;
    for (final row in reports) {
      if (_asInt(row['id']) == reportId) {
        report = row;
        break;
      }
    }
    final previousIsRead = report?['is_read'] == true;
    _reportStateStore.confirmLocalState(reportId, isRead: isRead);
    if (report == null || previousIsRead == isRead || !mounted) return;
    final currentReport = report;
    setState(() {
      currentReport['is_read'] = isRead;
      _changeUnreadCounts(currentReport, isRead ? -1 : 1);
    });
  }

  Future<void> _updateState(
    Map<String, dynamic> report, {
    bool? isRead,
    bool? isBookmarked,
  }) async {
    final id = _asInt(report['id']);
    if (id == null) return;
    final wasRead = report['is_read'] == true;
    final wasBookmarked = report['is_bookmarked'] == true;
    final response = await apiClient.patch(
      '/reports/$id/state/',
      body: {
        if (isRead != null) 'is_read': isRead,
        if (isBookmarked != null) 'is_bookmarked': isBookmarked,
      },
    );
    if (response.statusCode != 200) throw Exception();
    final returnedState = _asApiMap(_decodeApiJson(response.body));
    final confirmedRead = returnedState['is_read'] is bool
        ? returnedState['is_read'] as bool
        : isRead;
    final confirmedBookmarked = returnedState['is_bookmarked'] is bool
        ? returnedState['is_bookmarked'] as bool
        : isBookmarked;
    if (isRead != null || isBookmarked != null) {
      _reportStateStore.confirmLocalState(
        id,
        isRead: confirmedRead,
        isBookmarked: confirmedBookmarked,
      );
      for (final row in reports) {
        if (_asInt(row['id']) == id) {
          if (confirmedRead != null) row['is_read'] = confirmedRead;
          if (confirmedBookmarked != null)
            row['is_bookmarked'] = confirmedBookmarked;
        }
      }
      if (confirmedRead != null) report['is_read'] = confirmedRead;
      if (confirmedBookmarked != null)
        report['is_bookmarked'] = confirmedBookmarked;
    }
    if (mounted) {
      setState(() {
        if (confirmedRead != null && wasRead != confirmedRead) {
          _changeUnreadCounts(report, confirmedRead ? -1 : 1);
        }
        if (confirmedBookmarked != null &&
            wasBookmarked != confirmedBookmarked) {
          if (bookmarkedCount != null) {
            bookmarkedCount = bookmarkedCount! + (confirmedBookmarked ? 1 : -1);
          }
        }
      });
    }
  }

  void _changeUnreadCounts(Map<String, dynamic> report, int delta) {
    if (unreadCount != null) {
      unreadCount = (unreadCount! + delta).clamp(0, 1 << 30);
    }
    final governorate = report['governorate']?.toString();
    for (final row in governorates) {
      if (row['name']?.toString() == governorate) {
        final count = _asInt(row['unread_count']) ?? 0;
        row['unread_count'] = (count + delta).clamp(0, 1 << 30);
      }
    }
    final representativeId = _asInt(
      report['report_owner_representative'] ?? report['representative'],
    );
    for (final row in representatives) {
      if (_asInt(row['id']) == representativeId) {
        final count = _asInt(row['unread_report_count']) ?? 0;
        row['unread_report_count'] = (count + delta).clamp(0, 1 << 30);
      }
    }
  }

  Future<void> _performBulkReportState({
    required bool isRead,
    List<Map<String, dynamic>>? selected,
    bool allMatching = false,
    String? matchingQuery,
  }) async {
    final body = <String, dynamic>{
      'scope': allMatching ? 'matching' : 'selected',
      'is_read': isRead,
      if (!allMatching)
        'report_ids': (selected ?? [])
            .map((report) => _asInt(report['id']))
            .whereType<int>()
            .toList(),
    };
    final query = allMatching
        ? (matchingQuery ?? _reportQuery(includePaging: false))
        : '';
    final response = await apiClient.post(
      '/reports/bulk-state/${query.isEmpty ? '' : '?$query'}',
      body: body,
    );
    if (response.statusCode != 200) throw Exception();
    final responseData = _asApiMap(_decodeApiJson(response.body));
    final updatedIds =
        (responseData['updated_ids'] as List?)
            ?.map(_asInt)
            .whereType<int>()
            .toSet() ??
        <int>{};
    if (!mounted) return;
    setState(() {
      for (final report in reports) {
        final id = _asInt(report['id']);
        if (id != null && updatedIds.contains(id)) {
          _reportStateStore.confirmLocalState(id, isRead: isRead);
          report['is_read'] = isRead;
        }
      }
      _resetReportSelection();
    });
    await _loadReports();
  }

  Future<void> _markSelectedAs({required bool isRead}) async {
    if (isBulkStateInFlight || selectedReportIds.isEmpty) return;
    final selected = reports
        .where((report) => selectedReportIds.contains(_asInt(report['id'])))
        .toList();
    if (selected.isEmpty) return;
    setState(() => isBulkStateInFlight = true);
    try {
      await _performBulkReportState(isRead: isRead, selected: selected);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update selected reports.')),
        );
      }
    } finally {
      if (mounted) setState(() => isBulkStateInFlight = false);
    }
  }

  Future<void> _confirmMarkAllMatchingAsRead() async {
    if (isBulkStateInFlight) return;
    final matchingQuery = _reportQuery(includePaging: false);
    setState(() => isBulkStateInFlight = true);
    try {
      final previewResponse = await apiClient.get(
        '/reports/bulk-state/preview/?$matchingQuery',
      );
      if (previewResponse.statusCode != 200) throw Exception();
      final preview = _asApiMap(_decodeApiJson(previewResponse.body));
      final matchingCount = _asInt(preview['matching_count']) ?? 0;
      final unreadCount = _asInt(preview['unread_count']) ?? 0;
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Mark all matching reports as read?'),
          content: Text(
            'This will mark $unreadCount unread report${unreadCount == 1 ? '' : 's'} as read out of $matchingCount report${matchingCount == 1 ? '' : 's'} matching the current filters, including reports not loaded on this page.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Mark matching as read'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _performBulkReportState(
        isRead: true,
        allMatching: true,
        matchingQuery: matchingQuery,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not mark matching reports as read.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => isBulkStateInFlight = false);
    }
  }

  Future<bool> _deleteReport(Map<String, dynamic> report) async {
    if (!await showDeleteReportDialog(context)) return false;
    final id = _asInt(report['id']);
    if (id == null) return false;
    try {
      final response = await apiClient.delete('/reports/$id/');
      if (response.statusCode != 204 && response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not delete report.'),
        );
      }
      if (!mounted) return true;
      setState(() {
        reports.removeWhere((item) => _asInt(item['id']) == id);
        _reportStateStore.remove(id);
        if (report['is_read'] != true) {
          if (unreadCount != null) {
            unreadCount = unreadCount! > 0 ? unreadCount! - 1 : 0;
          }
          final governorate = report['governorate']?.toString();
          for (final row in governorates) {
            if (row['name']?.toString() == governorate) {
              final count = _asInt(row['unread_count']) ?? 0;
              row['unread_count'] = count > 0 ? count - 1 : 0;
            }
          }
          final representativeId = _asInt(
            report['report_owner_representative'] ?? report['representative'],
          );
          for (final row in representatives) {
            if (_asInt(row['id']) == representativeId) {
              final count = _asInt(row['unread_report_count']) ?? 0;
              row['unread_report_count'] = count > 0 ? count - 1 : 0;
            }
          }
        }
        if (report['is_bookmarked'] == true &&
            bookmarkedCount != null &&
            bookmarkedCount! > 0) {
          bookmarkedCount = bookmarkedCount! - 1;
        }
      });
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Exception: ', '')),
          ),
        );
      }
      return false;
    }
  }

  Widget _buildReportTypeFilter({bool compact = false}) {
    return SegmentedButton<String>(
      segments: [
        ButtonSegment(
          value: 'All',
          label: const Text('All', softWrap: false),
        ),
        ButtonSegment(
          value: 'Doctor',
          label: const Text('Doctors', softWrap: false),
          icon: compact ? null : const Icon(Icons.medical_services_outlined),
        ),
        ButtonSegment(
          value: 'Pharmacy',
          label: const Text('Pharmacies', softWrap: false),
          icon: compact ? null : const Icon(Icons.local_pharmacy_outlined),
        ),
      ],
      style: compact
          ? const ButtonStyle(
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 4),
              ),
            )
          : null,
      selected: {selectedType},
      onSelectionChanged: (selection) {
        _resetReportsViewport();
        setState(() {
          selectedType = selection.first;
          _resetReportSelection();
        });
        _loadReports();
      },
    );
  }

  Widget _buildReportClassificationFilter() {
    return Tooltip(
      message: 'Current linked doctor/pharmacy customer rating',
      child: DropdownButtonFormField<String>(
        initialValue: selectedClassification,
        decoration: const InputDecoration(
          labelText: 'Customer classification (linked rating)',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        isExpanded: true,
        items: const [
          DropdownMenuItem(
            value: 'All',
            child: Text('All classifications'),
          ),
          DropdownMenuItem(
            value: 'A+',
            child: Text('A+'),
          ),
          DropdownMenuItem(
            value: 'A',
            child: Text('A'),
          ),
          DropdownMenuItem(
            value: 'B',
            child: Text('B'),
          ),
          DropdownMenuItem(
            value: 'C',
            child: Text('C'),
          ),
          DropdownMenuItem(
            value: 'UNRATED',
            child: Text('Unrated'),
          ),
        ],
        onChanged: (value) {
          if (value == null) return;
          _resetReportsViewport();
          setState(() {
            selectedClassification = value;
            _resetReportSelection();
          });
          _loadReports();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = filteredReports;
    final activeQuerySignature = _reportQuery(includePaging: false);
    final countersReady = _counterQuerySignature == activeQuerySignature;
    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.extentAfter < 500) {
                _loadMoreReports();
              }
              return false;
            },
            child: RefreshIndicator(
              onRefresh: _loadReports,
              child: ListView(
                key: _reportsListKey,
                controller: _reportsScrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    decoration: const InputDecoration(
                      labelText: 'Search',
                      hintText: 'Customer, representative, report or date',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) {
                      searchText = value;
                      _reportsRequestGate.begin();
                      _searchDebounce?.cancel();
                      _searchDebounce = Timer(
                        const Duration(milliseconds: 180),
                        () {
                          if (!mounted) return;
                          _resetReportsViewport();
                          setState(() {
                            searchText = value;
                            _resetReportSelection();
                          });
                          _loadReports();
                        },
                      );
                    },
                  ),
                  if (isLoading) const LinearProgressIndicator(),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                          value: 'recent',
                          label: Text('Recent Reports'),
                        ),
                        ButtonSegment(value: 'all', label: Text('All Reports')),
                        ButtonSegment(
                          value: 'bookmarked',
                          label: Text('Bookmarked (${bookmarkedCount ?? '—'})'),
                        ),
                      ],
                      selected: {selectedView},
                      onSelectionChanged: (selection) {
                        _resetReportsViewport();
                        setState(() {
                          selectedView = selection.first;
                          _resetReportSelection();
                        });
                        _loadReports();
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final narrow = constraints.maxWidth < 600;
                      if (narrow) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildReportTypeFilter(compact: true),
                            const SizedBox(height: 12),
                            _buildReportClassificationFilter(),
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _buildReportTypeFilter()),
                          const SizedBox(width: 12),
                          Expanded(child: _buildReportClassificationFilter()),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: selectedRepresentativeId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All Representatives'),
                      ),
                      ...visibleRepresentatives.map(
                        (representative) => DropdownMenuItem<int?>(
                          value: _asInt(representative['id']),
                          child: Text(
                            representativeSelectionLabel(representative),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) {
                      _resetReportsViewport();
                      setState(() {
                        selectedRepresentativeId = value;
                        _resetReportSelection();
                      });
                      _loadReports();
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: selectedGovernorate,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Governorate',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All Governorates'),
                      ),
                      ...governorates.map(
                        (row) => DropdownMenuItem<String?>(
                          value: row['name']?.toString(),
                          child: Text(
                            '${row['name']} · unread ${row['unread_count'] ?? 0}',
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) {
                      _resetReportsViewport();
                      setState(() {
                        selectedGovernorate = value;
                        _resetReportSelection();
                      });
                      _loadReports();
                    },
                  ),
                  const SizedBox(height: 20),
                  if (countersReady)
                    Text(
                      'Filtered total: ${totalCount ?? '—'}  ·  '
                      'Viewer unread: ${unreadCount ?? '—'}  ·  '
                      'Loaded/displayed: ${filtered.length}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  else if (errorMessage == null)
                    const Row(
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Flexible(
                          child: Text('Loading matching report counters…'),
                        ),
                      ],
                    ),
                  if (errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        errorMessage!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (_canManageReportReads) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: isBulkStateInFlight
                              ? null
                              : _confirmMarkAllMatchingAsRead,
                          icon: const Icon(Icons.done_all),
                          label: const Text('Mark all matching as read'),
                        ),
                        OutlinedButton.icon(
                          onPressed: isBulkStateInFlight
                              ? null
                              : () => setState(() {
                                  selectionMode = !selectionMode;
                                  selectedReportIds.clear();
                                }),
                          icon: Icon(
                            selectionMode ? Icons.close : Icons.checklist,
                          ),
                          label: Text(
                            selectionMode
                                ? 'Cancel selection'
                                : 'Select reports',
                          ),
                        ),
                        if (selectionMode) ...[
                          Text(
                            '${selectedReportIds.length} loaded report${selectedReportIds.length == 1 ? '' : 's'} selected',
                          ),
                          OutlinedButton(
                            onPressed: isBulkStateInFlight || reports.isEmpty
                                ? null
                                : () => setState(() {
                                    if (selectedReportIds.length ==
                                        reports.length) {
                                      selectedReportIds.clear();
                                    } else {
                                      selectedReportIds
                                        ..clear()
                                        ..addAll(
                                          reports
                                              .map(
                                                (report) =>
                                                    _asInt(report['id']),
                                              )
                                              .whereType<int>(),
                                        );
                                    }
                                  }),
                            child: Text(
                              selectedReportIds.length == reports.length
                                  ? 'Clear loaded selection'
                                  : 'Select all loaded reports',
                            ),
                          ),
                          FilledButton.icon(
                            onPressed:
                                selectedReportIds.isEmpty || isBulkStateInFlight
                                ? null
                                : () => _markSelectedAs(isRead: true),
                            icon: const Icon(Icons.done),
                            label: const Text('Mark selected as read'),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                selectedReportIds.isEmpty || isBulkStateInFlight
                                ? null
                                : () => _markSelectedAs(isRead: false),
                            icon: const Icon(Icons.mark_email_unread_outlined),
                            label: const Text('Mark selected as unread'),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (filtered.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          child: Text('No submitted reports found'),
                        ),
                      ),
                    )
                  else
                    ...filtered.map(
                      (report) => _AdminRecentReportCard(
                        key: ValueKey('report-widget-${_asInt(report['id'])}'),
                        cardKey: _reportKeyFor(_asInt(report['id'])!),
                        report: report,
                        selectionMode: selectionMode,
                        isSelected: selectedReportIds.contains(
                          _asInt(report['id']),
                        ),
                        onSelectionChanged: selectionMode
                            ? (selected) => setState(() {
                                final id = _asInt(report['id']);
                                if (id == null) return;
                                if (selected) {
                                  selectedReportIds.add(id);
                                } else {
                                  selectedReportIds.remove(id);
                                }
                              })
                            : null,
                        onDelete: widget.role == 'representative'
                            ? null
                            : () => _deleteReport(report),
                        onStateChanged: ({bool? isRead, bool? isBookmarked}) =>
                            _updateState(
                              report,
                              isRead: isRead,
                              isBookmarked: isBookmarked,
                            ),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AdminRecentReportDetailsPage(
                              reportId: _asInt(report['id'])!,
                              onStateChanged:
                                  ({bool? isRead, bool? isBookmarked}) =>
                                      _updateState(
                                        report,
                                        isRead: isRead,
                                        isBookmarked: isBookmarked,
                                      ),
                              onReportReadStateChanged:
                                  _applyExternalReportReadState,
                              onDelete:
                                  widget.role == 'representative' ||
                                      widget.role == 'report_monitor'
                                  ? null
                                  : () => _deleteReport(report),
                              allowEdit: widget.role == 'representative',
                              onCustomerProfileChanged: () =>
                                  _loadReports(background: true),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (hasMoreReports)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Center(
                        child: loadingMoreReports
                            ? const CircularProgressIndicator(strokeWidth: 2)
                            : TextButton(
                                onPressed: _loadMoreReports,
                                child: const Text('Load more'),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_pendingNewReportIds.isNotEmpty)
            Positioned(
              top: 8,
              left: 16,
              right: 16,
              child: Align(
                alignment: Alignment.topCenter,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: TextButton.icon(
                    key: const Key('new-reports-button'),
                    onPressed: _loadLatestReports,
                    icon: const Icon(Icons.fiber_new_outlined),
                    label: const Text('New reports available'),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReportScrollAnchor {
  const _ReportScrollAnchor({required this.id, required this.globalTop});

  final int id;
  final double globalTop;
}

class _AdminRecentReportCard extends StatelessWidget {
  final Map<String, dynamic> report;
  final VoidCallback onTap;
  final Future<void> Function({bool? isRead, bool? isBookmarked})
  onStateChanged;
  final Future<bool> Function()? onDelete;
  final bool selectionMode;
  final bool isSelected;
  final ValueChanged<bool>? onSelectionChanged;
  final Key? cardKey;
  const _AdminRecentReportCard({
    super.key,
    required this.report,
    required this.onTap,
    required this.onStateChanged,
    this.cardKey,
    this.onDelete,
    this.selectionMode = false,
    this.isSelected = false,
    this.onSelectionChanged,
  });

  @override
  Widget build(BuildContext context) {
    final type = _reportType(report['customer_type']);
    final customer = report['customer_name']?.toString().trim() ?? '';
    final customerRating = _customerRatingValue(report);
    final representative =
        report['representative_name']?.toString().trim() ?? '';
    // A missing state is unknown, never an unread state.
    final isRead = report['is_read'] != false;
    final isBookmarked = report['is_bookmarked'] == true;
    return Card(
      key: cardKey,
      margin: const EdgeInsets.only(bottom: 12),
      color: reportUnreadRowColor(context, isRead),
      child: ListTile(
        selected: isSelected,
        onTap: selectionMode
            ? () => onSelectionChanged?.call(!isSelected)
            : onTap,
        contentPadding: const EdgeInsets.all(16),
        leading: selectionMode
            ? Checkbox(
                value: isSelected,
                onChanged: (value) => onSelectionChanged?.call(value == true),
              )
            : CircleAvatar(
                child: Icon(
                  type == 'Doctor'
                      ? Icons.medical_services_outlined
                      : type == 'Pharmacy'
                      ? Icons.local_pharmacy_outlined
                      : Icons.description_outlined,
                ),
              ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                customer.isEmpty ? 'Unknown customer' : customer,
                style: TextStyle(
                  fontWeight: isRead ? FontWeight.normal : FontWeight.bold,
                ),
              ),
            ),
            if (customerRating != null) ...[
              const SizedBox(width: 8),
              Chip(
                label: Text(customerRating),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text(
              '$type • ${representative.isEmpty ? 'Unassigned' : representative}',
            ),
            if (_customerArea(report).isNotEmpty)
              Text('Area: ${_customerArea(report)}'),
            if (customerRating != null) const Text('Customer rating'),
            Text(_reportValue(report['visit_date'])),
            if (_reportValue(report['governorate']).isNotEmpty)
              Text('Governorate: ${_reportValue(report['governorate'])}'),
            const SizedBox(height: 6),
            ReportPreviewText(text: _reportValue(report['report'])),
          ],
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) async {
            if (value == 'delete') {
              await onDelete!();
            } else {
              await onStateChanged(
                isRead: value == 'read'
                    ? true
                    : value == 'unread'
                    ? false
                    : null,
                isBookmarked: value == 'bookmark'
                    ? !isBookmarked
                    : value == 'unbookmark'
                    ? false
                    : null,
              );
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: isRead ? 'unread' : 'read',
              child: Text(isRead ? 'Mark as unread' : 'Mark as read'),
            ),
            PopupMenuItem(
              value: isBookmarked ? 'unbookmark' : 'bookmark',
              child: Text(isBookmarked ? 'Remove bookmark' : 'Bookmark'),
            ),
            if (onDelete != null)
              const PopupMenuItem(
                value: 'delete',
                child: Text('Delete report'),
              ),
          ],
        ),
      ),
    );
  }
}

class AdminRecentReportDetailsPage extends StatefulWidget {
  final int reportId;
  final Future<void> Function({bool? isRead, bool? isBookmarked})
  onStateChanged;
  final ReportReadStateChanged? onReportReadStateChanged;
  final Future<bool> Function()? onDelete;
  final bool allowEdit;
  final Future<void> Function()? onCustomerProfileChanged;

  const AdminRecentReportDetailsPage({
    super.key,
    required this.reportId,
    required this.onStateChanged,
    this.onReportReadStateChanged,
    this.onDelete,
    this.allowEdit = false,
    this.onCustomerProfileChanged,
  });

  @override
  State<AdminRecentReportDetailsPage> createState() =>
      _AdminRecentReportDetailsPageState();
}

class _AdminRecentReportDetailsPageState
    extends State<AdminRecentReportDetailsPage> {
  Map<String, dynamic>? report;
  bool isLoading = true;
  String? errorMessage;
  int _detailRequestGeneration = 0;
  bool _sendingCelebration = false;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    final generation = ++_detailRequestGeneration;
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final response = await apiClient.get('/reports/${widget.reportId}/');
      if (response.statusCode != 200) throw Exception();
      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map || _asInt(decoded['id']) != widget.reportId) {
        throw const ApiResponseFormatException();
      }
      final customerType = decoded['customer_type'];
      if (customerType != null &&
          customerType != 'doctor' &&
          customerType != 'pharmacy') {
        throw const ApiResponseFormatException();
      }
      if (decoded['is_draft'] == true) {
        throw const _DraftReportException();
      }
      if (decoded['is_draft'] is! bool) {
        throw const ApiResponseFormatException();
      }
      if (!mounted || generation != _detailRequestGeneration) return;
      setState(() {
        report = _asApiMap(decoded);
        isLoading = false;
      });
    } on _DraftReportException {
      if (!mounted || generation != _detailRequestGeneration) return;
      setState(() {
        isLoading = false;
        errorMessage = 'This is a draft report.';
      });
    } catch (_) {
      if (!mounted || generation != _detailRequestGeneration) return;
      setState(() {
        isLoading = false;
        errorMessage = 'Could not load report details.';
      });
    }
  }

  Future<void> _updateState({bool? isRead, bool? isBookmarked}) async {
    final current = report;
    if (current == null) return;
    try {
      await widget.onStateChanged(isRead: isRead, isBookmarked: isBookmarked);
      if (!mounted) return;
      setState(() {
        if (isRead != null) current['is_read'] = isRead;
        if (isBookmarked != null) current['is_bookmarked'] = isBookmarked;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update report state.')),
      );
    }
  }

  Future<void> _sendCelebration() async {
    if (_sendingCelebration || report == null) return;
    String? serverError;
    setState(() => _sendingCelebration = true);
    try {
      final key =
          'report-${widget.reportId}-${DateTime.now().microsecondsSinceEpoch}';
      final response = await apiClient.post(
        '/reports/${widget.reportId}/celebrate/',
        body: {'idempotency_key': key},
      );
      if (response.statusCode != 200 && response.statusCode != 201) {
        serverError = safeApiErrorMessage(
          response.statusCode,
          response.body,
          fallback: 'Could not send celebration.',
        );
        throw Exception();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Celebration sent.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(serverError ?? 'Could not send celebration.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _sendingCelebration = false);
    }
  }

  Future<void> _deleteReport() async {
    final deleted = await widget.onDelete?.call() ?? false;
    if (deleted && mounted) Navigator.of(context).pop();
  }

  Future<void> _editReport() async {
    final current = report;
    if (!widget.allowEdit || current == null || !mounted) return;
    final type = current['customer_type'];
    final id = _asInt(
      type == 'doctor' ? current['doctor'] : current['pharmacy'],
    );
    if (id == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddVisitReportPage(
          doctorId: type == 'doctor' ? id : null,
          pharmacyId: type == 'pharmacy' ? id : null,
          customerName: _customerName(current),
          existingReport: current,
        ),
      ),
    );
    if (mounted) await _loadReport();
  }

  Future<void> _openCustomerProfile() async {
    final current = report;
    if (current == null || !mounted) return;
    final type = current['customer_type'];
    final id = _asInt(
      type == 'doctor' ? current['doctor'] : current['pharmacy'],
    );
    if (id == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => type == 'doctor'
            ? DoctorDetailsPage(
                doctorId: id,
                doctorName: _customerName(current),
                onReportReadStateChanged: widget.onReportReadStateChanged,
              )
            : PharmacistDetailsPage(
                pharmacyId: id,
                pharmacistName: _customerName(current),
                onReportReadStateChanged: widget.onReportReadStateChanged,
              ),
      ),
    );
    if (mounted) {
      await _loadReport();
      await widget.onCustomerProfileChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report Details'), actions: [
        IconButton(tooltip: 'Refresh report', onPressed: isLoading ? null : _loadReport, icon: const Icon(Icons.refresh)),
      ]),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(errorMessage!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loadReport,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        _AdminInfoRow(
                          label: 'Customer',
                          value: _customerName(report!),
                          onTap: _openCustomerProfile,
                        ),
                        if (_customerArea(report!).isNotEmpty) ...[
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Area',
                            value: _customerArea(report!),
                          ),
                        ],
                        if (_customerRatingValue(report!) != null) ...[
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Customer rating',
                            value: _customerRatingValue(report!)!,
                          ),
                        ],
                        const Divider(),
                        _AdminInfoRow(
                          label: 'Type',
                          value: _reportType(report!['customer_type']),
                        ),
                        const Divider(),
                        _AdminInfoRow(
                          label: 'Representative',
                          value: report!['representative'] == null
                              ? 'Unassigned'
                              : _reportValue(report!['representative_name']),
                        ),
                        const Divider(),
                        _AdminInfoRow(
                          label: 'Governorate',
                          value: _reportValue(report!['governorate']).isEmpty
                              ? 'Unspecified'
                              : _reportValue(report!['governorate']),
                        ),
                        const Divider(),
                        _AdminInfoRow(
                          label: 'Visit Date',
                          value: _reportValue(report!['visit_date']),
                        ),
                        const Divider(),
                        _AdminInfoRow(
                          label: 'Created At',
                          value: _reportValue(report!['created_at']),
                        ),
                        const Divider(),
                        _AdminInfoRow(
                          label: 'Updated At',
                          value: _reportValue(report!['updated_at']),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ReportEvaluationPanel(
                  reportId: widget.reportId,
                  report: report!,
                  apiClient: apiClient,
                  canEdit:
                      AppSession.user?['role']?.toString() == 'general_manager',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    if (widget.allowEdit)
                      OutlinedButton.icon(
                        onPressed: _editReport,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit report'),
                      ),
                    if (AppSession.user?['role']?.toString() ==
                        'general_manager')
                      OutlinedButton.icon(
                        key: const Key('send-report-celebration'),
                        onPressed: _sendingCelebration
                            ? null
                            : _sendCelebration,
                        icon: const Icon(Icons.celebration_outlined),
                        label: Text(
                          _sendingCelebration ? 'Sending…' : 'Send celebration',
                        ),
                      ),
                    FilledButton.tonal(
                      onPressed: () => _updateState(
                        isRead: report!['is_read'] == true ? false : true,
                      ),
                      child: Text(
                        report!['is_read'] == true
                            ? 'Mark as unread'
                            : 'Mark as read',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _updateState(
                        isBookmarked: report!['is_bookmarked'] != true,
                      ),
                      icon: Icon(
                        report!['is_bookmarked'] == true
                            ? Icons.bookmark
                            : Icons.bookmark_border,
                      ),
                      label: Text(
                        report!['is_bookmarked'] == true
                            ? 'Remove bookmark'
                            : 'Bookmark',
                      ),
                    ),
                    if (widget.onDelete != null)
                      OutlinedButton.icon(
                        onPressed: _deleteReport,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete report'),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'Full Report',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _reportValue(report!['report']),
                      style: const TextStyle(fontSize: 16, height: 1.5),
                    ),
                  ),
                ),
                if ((report!['product_questions'] as List?)?.isNotEmpty ==
                    true) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Product Manager questions',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  ...((report!['product_questions'] as List?) ?? const []).map((
                    raw,
                  ) {
                    final question = _asApiMap(raw);
                    return Card(
                      child: ListTile(
                        title: Text(
                          question['question_text']?.toString() ?? '-',
                        ),
                        subtitle: Text(
                          '${question['status'] ?? 'open'}\n${question['answer_text'] ?? 'Awaiting answer'}${question['answer_edited_at'] != null ? '\nEdited' : ''}',
                        ),
                      ),
                    );
                  }),
                ],
                if ((report!['related_customers'] as List?)?.isNotEmpty ==
                    true) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Related customers',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  ...((report!['related_customers'] as List?) ?? const []).map((
                    raw,
                  ) {
                    final related = _asApiMap(raw);
                    final type = related['type']?.toString();
                    final id = _asInt(related['id']);
                    return Card(
                      child: ListTile(
                        title: Text(related['name']?.toString() ?? '-'),
                        subtitle: Text(
                          '${type == 'doctor' ? 'Doctor' : 'Pharmacy'} · ${related['area_name'] ?? ''}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: id == null
                            ? null
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => type == 'doctor'
                                      ? DoctorDetailsPage(
                                          doctorId: id,
                                          doctorName:
                                              related['name']?.toString() ??
                                              '-',
                                        )
                                      : PharmacistDetailsPage(
                                          pharmacyId: id,
                                          pharmacistName:
                                              related['name']?.toString() ??
                                              '-',
                                        ),
                                ),
                              ),
                      ),
                    );
                  }),
                ],
              ],
            ),
    );
  }
}

class ReportPreviewText extends StatelessWidget {
  const ReportPreviewText({super.key, required this.text});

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
        final continues = painter.didExceedMaxLines;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (continues)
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

Future<bool> showDeleteReportDialog(BuildContext context) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Delete report?'),
          content: const Text(
            'This report will be permanently deleted and cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ??
      false;
}

class _DraftReportException implements Exception {
  const _DraftReportException();
}

String _customerName(Map<String, dynamic> report) {
  final name = report['customer_name']?.toString().trim() ?? '';
  return name.isEmpty ? 'Unknown customer' : name;
}

String _customerArea(Map<String, dynamic> report) {
  return report['customer_area_name']?.toString().trim() ?? '';
}

String? _customerRatingValue(Map<String, dynamic> report) {
  final type = report['customer_type'];
  if (type != 'doctor' && type != 'pharmacy') return null;
  final rating = report['customer_rating']?.toString().trim() ?? '';
  return rating.isEmpty ? null : ratingDisplayLabel(rating);
}

String ratingDisplayLabel(dynamic value) {
  final rating = value?.toString().trim() ?? '';
  return rating == 'UNRATED' ? 'غير مقيّم' : rating;
}

String _reportValue(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? 'Not provided' : text;
}

String _reportType(dynamic value) {
  if (value == 'doctor') return 'Doctor';
  if (value == 'pharmacy') return 'Pharmacy';
  return 'Unknown type';
}

String _adminLeaveStatus(Map<String, dynamic> leave) {
  final start = DateTime.tryParse(leave['start_date']?.toString() ?? '');
  final end = DateTime.tryParse(leave['end_date']?.toString() ?? '');
  if (start == null || end == null) return 'Previous';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (start.isAfter(today)) return 'Upcoming';
  if (end.isBefore(today)) return 'Previous';
  return 'Current';
}

String _adminLeaveValue(Object? value, {String fallback = 'Not provided'}) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

bool _isValidAdminLeave(Map<String, dynamic> leave) {
  final startText = leave['start_date']?.toString().trim() ?? '';
  final endText = leave['end_date']?.toString().trim() ?? '';
  return _asInt(leave['id']) != null &&
      _asInt(leave['representative']) != null &&
      startText.isNotEmpty &&
      endText.isNotEmpty &&
      DateTime.tryParse(startText) != null &&
      DateTime.tryParse(endText) != null;
}

class AdminLeavesPage extends StatefulWidget {
  final String role;

  const AdminLeavesPage({super.key, required this.role});

  @override
  State<AdminLeavesPage> createState() => _AdminLeavesPageState();
}

class _AdminLeavesPageState extends State<AdminLeavesPage> {
  List<Map<String, dynamic>> leaves = [];
  List<Map<String, dynamic>> representatives = [];
  bool loading = true;
  String? error;
  String selectedStatus = 'All';
  int? representativeId;
  String searchText = '';

  bool get canManage => widget.role == 'general_manager';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/leaves/'),
        apiClient.get('/representatives/'),
      ]);
      if (responses[0].statusCode != 200) {
        throw Exception(
          _apiErrorMessage(responses[0].body, 'Could not load leaves.'),
        );
      }
      if (responses[1].statusCode != 200) {
        throw Exception(
          _apiErrorMessage(
            responses[1].body,
            'Could not load representatives.',
          ),
        );
      }
      final loadedLeaves = _decodeApiList(
        _decodeApiJson(responses[0].body),
        allowWrappedResults: true,
      );
      if (loadedLeaves.any((leave) => !_isValidAdminLeave(leave))) {
        throw const ApiResponseFormatException();
      }
      final loadedRepresentatives = _decodeApiList(
        _decodeApiJson(responses[1].body),
        allowWrappedResults: true,
      );
      if (!mounted) return;
      setState(() {
        leaves = loadedLeaves;
        representatives = loadedRepresentatives;
        if (representativeId != null &&
            !representatives.any(
              (rep) => _asInt(rep['id']) == representativeId,
            )) {
          representativeId = null;
        }
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception is ApiResponseFormatException
            ? ApiResponseFormatException.message
            : _exceptionMessage(exception, 'Could not load leaves.');
      });
    }
  }

  Future<void> _add() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AdminLeaveFormPage()),
    );
    if (created != true || !mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Leave created successfully.')),
    );
  }

  Future<void> _open(Map<String, dynamic> leave) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminLiveLeaveDetailsPage(
          leaveId: _asInt(leave['id'])!,
          role: widget.role,
        ),
      ),
    );
    if (!mounted || result == null) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'deleted'
              ? 'Leave deleted successfully.'
              : 'Leave updated successfully.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = normalizeSmartSearch(searchText);
    final filtered = leaves.where((leave) {
      final status = _adminLeaveStatus(leave);
      final matchesStatus = selectedStatus == 'All' || status == selectedStatus;
      final matchesRepresentative =
          representativeId == null ||
          _asInt(leave['representative']) == representativeId;
      final haystack = [
        leave['representative_name'],
        leave['reason'],
        leave['start_date'],
        leave['end_date'],
      ].whereType<Object>().join(' ').toLowerCase();
      return matchesStatus && matchesRepresentative && haystack.contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Representative Leaves'),
        actions: [
          if (canManage)
            IconButton(
              tooltip: 'Add Leave',
              onPressed: loading ? null : _add,
              icon: const Icon(Icons.add),
            ),
          IconButton(
            tooltip: 'Gift Recycle Bin',
            onPressed: loading
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GiftRecycleBinPage(),
                    ),
                  ),
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? _AdminLeaveLoadError(message: error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search',
                      hintText: 'Representative, reason, start or end date',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => searchText = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: representativeId,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All Representatives'),
                      ),
                      ...representatives
                          .where((rep) => _asInt(rep['id']) != null)
                          .map(
                            (rep) => DropdownMenuItem<int?>(
                              value: _asInt(rep['id']),
                              child: Text(_representativeDisplayName(rep)),
                            ),
                          ),
                    ],
                    onChanged: (value) =>
                        setState(() => representativeId = value),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'All', label: Text('All')),
                      ButtonSegment(value: 'Current', label: Text('Current')),
                      ButtonSegment(value: 'Upcoming', label: Text('Upcoming')),
                      ButtonSegment(value: 'Previous', label: Text('Previous')),
                    ],
                    selected: {selectedStatus},
                    onSelectionChanged: (selection) =>
                        setState(() => selectedStatus = selection.first),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '${filtered.length} Leave Records',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (filtered.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No leave records found')),
                      ),
                    ),
                  ...filtered.map(
                    (leave) => _AdminLiveLeaveCard(
                      leave: leave,
                      onTap: () => _open(leave),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _AdminLeaveLoadError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _AdminLeaveLoadError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class _AdminLiveLeaveCard extends StatelessWidget {
  final Map<String, dynamic> leave;
  final VoidCallback onTap;

  const _AdminLiveLeaveCard({required this.leave, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final status = _adminLeaveStatus(leave);
    final reason = leave['reason']?.toString().trim() ?? '';
    final icon = status == 'Current'
        ? Icons.beach_access
        : status == 'Upcoming'
        ? Icons.schedule
        : Icons.history;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(child: Icon(icon)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _adminLeaveValue(
                        leave['representative_name'],
                        fallback: 'Unknown representative',
                      ),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('Status: $status'),
                    const SizedBox(height: 4),
                    Text('From: ${leave['start_date']}'),
                    const SizedBox(height: 4),
                    Text('To: ${leave['end_date']}'),
                    if (reason.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Reason: $reason',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminLiveLeaveDetailsPage extends StatefulWidget {
  final int leaveId;
  final String role;

  const AdminLiveLeaveDetailsPage({
    super.key,
    required this.leaveId,
    required this.role,
  });

  @override
  State<AdminLiveLeaveDetailsPage> createState() =>
      _AdminLiveLeaveDetailsPageState();
}

class _AdminLiveLeaveDetailsPageState extends State<AdminLiveLeaveDetailsPage> {
  Map<String, dynamic>? leave;
  bool loading = true;
  bool working = false;
  bool changed = false;
  bool allowingPop = false;
  String? error;

  bool get canManage => widget.role == 'general_manager';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await apiClient.get('/leaves/${widget.leaveId}/');
      if (response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not load leave details.'),
        );
      }
      final data = _decodeApiMap(response.body);
      if (_asInt(data['id']) != widget.leaveId || !_isValidAdminLeave(data)) {
        throw const ApiResponseFormatException();
      }
      if (!mounted) return;
      setState(() {
        leave = data;
        loading = false;
        working = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        working = false;
        error = exception is ApiResponseFormatException
            ? ApiResponseFormatException.message
            : _exceptionMessage(exception, 'Could not load leave details.');
      });
    }
  }

  Future<void> _edit() async {
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => AdminLeaveFormPage(leave: leave)),
    );
    if (updated != true || !mounted) return;
    changed = true;
    await _load();
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Leave?'),
        content: const Text('Delete this leave record? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => working = true);
    try {
      final response = await apiClient.delete('/leaves/${widget.leaveId}/');
      if (response.statusCode != 204) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not delete leave.'),
        );
      }
      if (!mounted) return;
      _finish('deleted');
    } catch (exception) {
      if (!mounted) return;
      setState(() => working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _exceptionMessage(exception, 'Could not delete leave.'),
          ),
        ),
      );
    }
  }

  void _finish(String? result) {
    if (allowingPop) return;
    setState(() => allowingPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, result);
    });
  }

  void _close() => _finish(changed ? 'updated' : null);

  @override
  Widget build(BuildContext context) {
    final data = leave;
    return PopScope(
      canPop: allowingPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Leave Details'),
          leading: IconButton(
            onPressed: _close,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            if (canManage && data != null && !loading) ...[
              IconButton(
                tooltip: 'Edit Leave',
                onPressed: working ? null : _edit,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Delete Leave',
                onPressed: working ? null : _delete,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
            ? _AdminLeaveLoadError(message: error!, onRetry: _load)
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _AdminInfoRow(
                            label: 'Representative',
                            value: _adminLeaveValue(
                              data!['representative_name'],
                              fallback: 'Unknown representative',
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Status',
                            value: _adminLeaveStatus(data),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Start Date',
                            value: data['start_date'].toString(),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'End Date',
                            value: data['end_date'].toString(),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Reason',
                            value: _adminLeaveValue(
                              data['reason'],
                              fallback: 'No reason provided',
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Created At',
                            value: _adminLeaveValue(data['created_at']),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Updated At',
                            value: _adminLeaveValue(data['updated_at']),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class AdminLeaveFormPage extends StatefulWidget {
  final Map<String, dynamic>? leave;

  const AdminLeaveFormPage({super.key, this.leave});

  @override
  State<AdminLeaveFormPage> createState() => _AdminLeaveFormPageState();
}

class _AdminLeaveFormPageState extends State<AdminLeaveFormPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController startDateController;
  late final TextEditingController endDateController;
  late final TextEditingController reasonController;
  List<Map<String, dynamic>> representatives = [];
  int? representativeId;
  bool loading = true;
  bool saving = false;
  String? error;

  bool get editing => widget.leave != null;

  @override
  void initState() {
    super.initState();
    final leave = widget.leave;
    representativeId = _asInt(leave?['representative']);
    startDateController = TextEditingController(
      text: leave?['start_date']?.toString() ?? '',
    );
    endDateController = TextEditingController(
      text: leave?['end_date']?.toString() ?? '',
    );
    reasonController = TextEditingController(
      text: leave?['reason']?.toString() ?? '',
    );
    _loadRepresentatives();
  }

  Future<void> _loadRepresentatives() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await apiClient.get('/representatives/');
      if (response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not load representatives.'),
        );
      }
      final loaded = _decodeApiList(
        _decodeApiJson(response.body),
        allowWrappedResults: true,
      );
      if (!mounted) return;
      setState(() {
        representatives = loaded;
        loading = false;
        error = null;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = _exceptionMessage(exception, 'Could not load representatives.');
      });
    }
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate(TextEditingController controller) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(controller.text) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null) {
      controller.text = _formatDate(selected);
      formKey.currentState?.validate();
    }
  }

  Future<void> _save() async {
    if (!formKey.currentState!.validate()) return;
    final start = DateTime.tryParse(startDateController.text);
    final end = DateTime.tryParse(endDateController.text);
    if (representativeId == null || start == null || end == null) return;
    setState(() {
      saving = true;
      error = null;
    });
    final body = <String, dynamic>{
      'representative': representativeId,
      'start_date': startDateController.text,
      'end_date': endDateController.text,
      'reason': reasonController.text.trim(),
    };
    try {
      final response = editing
          ? await apiClient.patch('/leaves/${widget.leave!['id']}/', body: body)
          : await apiClient.post('/leaves/', body: body);
      final expected = editing ? 200 : 201;
      if (response.statusCode != expected) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not save leave.'),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = _exceptionMessage(exception, 'Could not save leave.');
      });
    }
  }

  @override
  void dispose() {
    startDateController.dispose();
    endDateController.dispose();
    reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit Leave' : 'Add Leave')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null && representatives.isEmpty
          ? _AdminLeaveLoadError(message: error!, onRetry: _loadRepresentatives)
          : Form(
              key: formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: representativeId,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: representatives
                        .where((rep) => _asInt(rep['id']) != null)
                        .map(
                          (rep) => DropdownMenuItem<int>(
                            value: _asInt(rep['id'])!,
                            child: Text(_representativeDisplayName(rep)),
                          ),
                        )
                        .toList(),
                    onChanged: saving
                        ? null
                        : (value) => setState(() => representativeId = value),
                    validator: (value) =>
                        value == null ? 'Representative is required' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: startDateController,
                    readOnly: true,
                    onTap: saving ? null : () => _pickDate(startDateController),
                    decoration: const InputDecoration(
                      labelText: 'Start date',
                      prefixIcon: Icon(Icons.calendar_today_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        value == null || DateTime.tryParse(value) == null
                        ? 'Start date is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: endDateController,
                    readOnly: true,
                    onTap: saving ? null : () => _pickDate(endDateController),
                    decoration: const InputDecoration(
                      labelText: 'End date',
                      prefixIcon: Icon(Icons.event_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final end = DateTime.tryParse(value ?? '');
                      if (end == null) return 'End date is required';
                      final start = DateTime.tryParse(startDateController.text);
                      if (start != null && end.isBefore(start)) {
                        return 'End date cannot be before start date';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: reasonController,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Reason (optional)',
                      alignLabelWithHint: true,
                      prefixIcon: Icon(Icons.notes_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: saving ? null : _save,
                    icon: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(saving ? 'Saving...' : 'Save Leave'),
                  ),
                ],
              ),
            ),
    );
  }
}

class AdminAllGiftsPage extends StatefulWidget {
  final String role;

  const AdminAllGiftsPage({super.key, required this.role});

  @override
  State<AdminAllGiftsPage> createState() => _AdminAllGiftsPageState();
}

class _AdminAllGiftsPageState extends State<AdminAllGiftsPage> {
  List<Map<String, dynamic>> gifts = [];
  List<Map<String, dynamic>> representatives = [];
  bool loading = true;
  String? error;
  String status = 'all';
  int? representativeId;
  String search = '';

  bool get canManage => widget.role == 'general_manager';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/gifts/'),
        apiClient.get('/representatives/'),
      ]);
      if (responses[0].statusCode != 200) {
        throw Exception(
          _apiErrorMessage(responses[0].body, 'Could not load gifts.'),
        );
      }
      if (responses[1].statusCode != 200) {
        throw Exception(
          _apiErrorMessage(
            responses[1].body,
            'Could not load representatives.',
          ),
        );
      }
      final loadedGifts = _decodeApiList(
        _decodeApiJson(responses[0].body),
        allowWrappedResults: true,
      );
      final loadedRepresentatives = _decodeApiList(
        _decodeApiJson(responses[1].body),
        allowWrappedResults: true,
      );
      for (final gift in loadedGifts) {
        final type = gift['customer_type']?.toString();
        final giftStatus = gift['status']?.toString();
        if (_asInt(gift['id']) == null ||
            gift['delivered'] is! bool ||
            gift['is_periodic'] is! bool ||
            (type != null && type != 'doctor' && type != 'pharmacy') ||
            !const ['upcoming', 'overdue', 'completed'].contains(giftStatus)) {
          throw const ApiResponseFormatException();
        }
      }
      if (!mounted) return;
      setState(() {
        gifts = loadedGifts;
        representatives = loadedRepresentatives;
        if (representativeId != null &&
            !representatives.any(
              (rep) => _asInt(rep['id']) == representativeId,
            )) {
          representativeId = null;
        }
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception is ApiResponseFormatException
            ? ApiResponseFormatException.message
            : _exceptionMessage(exception, 'Could not load gifts.');
      });
    }
  }

  Future<void> _add() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AdminGiftFormPage()),
    );
    if (created != true || !mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Gift created successfully.')));
    await _load();
  }

  Future<void> _open(Map<String, dynamic> gift) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminLiveGiftDetailsPage(
          giftId: _asInt(gift['id'])!,
          role: widget.role,
        ),
      ),
    );
    if (!mounted) return;
    await _load();
    if (!mounted || result == null) return;
    final message = result == 'deleted'
        ? 'Gift deleted successfully.'
        : 'Gift updated successfully.';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final query = normalizeSmartSearch(search);
    final filtered = gifts.where((gift) {
      final matchesStatus = status == 'all' || gift['status'] == status;
      final matchesRepresentative =
          representativeId == null ||
          _asInt(gift['representative']) == representativeId;
      final haystack = [
        gift['customer_name'],
        gift['representative_name'],
        gift['gift_type'],
        gift['notes'],
        gift['gift_date'],
      ].whereType<Object>().join(' ').toLowerCase();
      return matchesStatus && matchesRepresentative && haystack.contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('All Gifts & Reminders'),
        actions: [
          if (canManage)
            IconButton(
              tooltip: 'Add Gift',
              onPressed: loading ? null : _add,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? _AdminGiftLoadError(message: error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search',
                      hintText: 'Customer, representative, gift, notes or date',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => search = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: representativeId,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All Representatives'),
                      ),
                      ...representatives
                          .where((rep) => _asInt(rep['id']) != null)
                          .map(
                            (rep) => DropdownMenuItem<int?>(
                              value: _asInt(rep['id']),
                              child: Text(_representativeDisplayName(rep)),
                            ),
                          ),
                    ],
                    onChanged: (value) =>
                        setState(() => representativeId = value),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'all', label: Text('All')),
                      ButtonSegment(value: 'upcoming', label: Text('Upcoming')),
                      ButtonSegment(value: 'overdue', label: Text('Overdue')),
                      ButtonSegment(
                        value: 'completed',
                        label: Text('Completed'),
                      ),
                    ],
                    selected: {status},
                    onSelectionChanged: (selection) =>
                        setState(() => status = selection.first),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '${filtered.length} Gift Records',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (filtered.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No gift records found')),
                      ),
                    ),
                  ...filtered.map(
                    (gift) => _AdminLiveGiftCard(
                      gift: gift,
                      onTap: () => _open(gift),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

String _giftStatusLabel(Object? value) {
  switch (value?.toString()) {
    case 'completed':
      return 'Completed';
    case 'overdue':
      return 'Overdue';
    default:
      return 'Upcoming';
  }
}

String _giftDisplayValue(Object? value, {String fallback = 'Not provided'}) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

class _AdminGiftLoadError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _AdminGiftLoadError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

String _giftRecurrenceLabel(Map<String, dynamic> gift) {
  if (gift['is_periodic'] != true) return 'One time';
  final display = gift['recurrence_display']?.toString().trim() ?? '';
  if (display.isNotEmpty) return display;
  switch (gift['recurrence_frequency']?.toString()) {
    case 'weekly':
      return 'Weekly';
    case 'monthly':
      return 'Monthly';
    case 'every_three_months':
      return 'Every Three Months';
    case 'every_four_months':
      return 'Every 4 months';
    case 'every_six_months':
      return 'Every 6 months';
    case 'yearly':
      return 'Every year';
    default:
      return 'Periodic';
  }
}

String _giftCustomerTypeLabel(Object? value) =>
    value?.toString() == 'pharmacy' ? 'Pharmacy' : 'Doctor';

class _AdminLiveGiftCard extends StatelessWidget {
  final Map<String, dynamic> gift;
  final VoidCallback onTap;

  const _AdminLiveGiftCard({required this.gift, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final giftStatus = gift['status']?.toString();
    final periodic = gift['is_periodic'] == true;
    final nextReminder = gift['next_reminder_date']?.toString().trim() ?? '';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                child: Icon(
                  giftStatus == 'overdue'
                      ? Icons.warning_amber_outlined
                      : giftStatus == 'completed'
                      ? Icons.check_circle_outline
                      : Icons.notifications_active_outlined,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _giftDisplayValue(
                        gift['customer_name'],
                        fallback: 'Unknown customer',
                      ),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_giftCustomerTypeLabel(gift['customer_type'])} • ${_giftStatusLabel(giftStatus)}',
                    ),
                    const SizedBox(height: 8),
                    _AdminInfoRow(
                      label: 'Representative',
                      value: _giftDisplayValue(
                        gift['representative_name'],
                        fallback: 'Unassigned',
                      ),
                    ),
                    _AdminInfoRow(
                      label: 'Gift',
                      value: _displayRepresentativeValue(gift['gift_type']),
                    ),
                    _AdminInfoRow(
                      label: 'Gift date',
                      value: _displayRepresentativeValue(gift['gift_date']),
                    ),
                    _AdminInfoRow(
                      label: 'Recurrence',
                      value: _giftRecurrenceLabel(gift),
                    ),
                    if (periodic && nextReminder.isNotEmpty)
                      _AdminInfoRow(
                        label: 'Next reminder',
                        value: nextReminder,
                      ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminLiveGiftDetailsPage extends StatefulWidget {
  final int giftId;
  final String role;

  const AdminLiveGiftDetailsPage({
    super.key,
    required this.giftId,
    required this.role,
  });

  @override
  State<AdminLiveGiftDetailsPage> createState() =>
      _AdminLiveGiftDetailsPageState();
}

class _AdminLiveGiftDetailsPageState extends State<AdminLiveGiftDetailsPage> {
  Map<String, dynamic>? gift;
  bool loading = true;
  bool working = false;
  bool changed = false;
  bool allowingPop = false;
  String? error;

  bool get canManage => widget.role == 'general_manager';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await apiClient.get('/gifts/${widget.giftId}/');
      if (response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not load gift details.'),
        );
      }
      final data = _decodeApiMap(response.body);
      final type = data['customer_type']?.toString();
      final status = data['status']?.toString();
      if (_asInt(data['id']) != widget.giftId ||
          data['delivered'] is! bool ||
          data['is_periodic'] is! bool ||
          (type != null && type != 'doctor' && type != 'pharmacy') ||
          !const ['upcoming', 'overdue', 'completed'].contains(status)) {
        throw const ApiResponseFormatException();
      }
      if (!mounted) return;
      setState(() {
        gift = data;
        loading = false;
        working = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        working = false;
        error = exception is ApiResponseFormatException
            ? ApiResponseFormatException.message
            : _exceptionMessage(exception, 'Could not load gift details.');
      });
    }
  }

  Future<void> _edit() async {
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => AdminGiftFormPage(gift: gift)),
    );
    if (updated == true && mounted) {
      changed = true;
      await _load();
    }
  }

  Future<bool> _confirm(String title, String content) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _markDelivered() async {
    if (!await _confirm(
      'Mark Delivered?',
      'Confirm that this gift occurrence has been delivered.',
    )) {
      return;
    }
    setState(() => working = true);
    try {
      final response = await apiClient.patch(
        '/gifts/${widget.giftId}/',
        body: {'delivered': true},
      );
      if (response.statusCode != 200) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not mark gift delivered.'),
        );
      }
      if (!mounted) return;
      changed = true;
      await _load();
    } catch (exception) {
      if (!mounted) return;
      setState(() => working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _exceptionMessage(exception, 'Could not mark gift delivered.'),
          ),
        ),
      );
    }
  }

  Future<void> _delete() async {
    if (!await _confirm(
      'Delete Gift?',
      'Delete this gift occurrence? This cannot be undone.',
    )) {
      return;
    }
    setState(() => working = true);
    try {
      final response = await apiClient.delete('/gifts/${widget.giftId}/');
      if (response.statusCode != 204) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not delete gift.'),
        );
      }
      if (!mounted) return;
      _finish('deleted');
    } catch (exception) {
      if (!mounted) return;
      setState(() => working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_exceptionMessage(exception, 'Could not delete gift.')),
        ),
      );
    }
  }

  void _finish(String? result) {
    if (allowingPop) return;
    setState(() => allowingPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, result);
    });
  }

  void _close() => _finish(changed ? 'updated' : null);

  @override
  Widget build(BuildContext context) {
    final data = gift;
    return PopScope(
      canPop: allowingPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Gift Details'),
          leading: IconButton(
            onPressed: _close,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            if (canManage && data != null && !loading) ...[
              IconButton(
                tooltip: 'Edit Gift',
                onPressed: working ? null : _edit,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Delete Gift',
                onPressed: working ? null : _delete,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
            ? _AdminGiftLoadError(message: error!, onRetry: _load)
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        children: [
                          const CircleAvatar(
                            radius: 36,
                            child: Icon(Icons.card_giftcard_outlined, size: 34),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _displayRepresentativeValue(data!['gift_type']),
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            _giftDisplayValue(
                              data['customer_name'],
                              fallback: 'Unknown customer',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _AdminInfoRow(
                            label: 'Customer',
                            value: _giftDisplayValue(
                              data['customer_name'],
                              fallback: 'Unknown customer',
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Customer Type',
                            value: _giftCustomerTypeLabel(
                              data['customer_type'],
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Representative',
                            value: _giftDisplayValue(
                              data['representative_name'],
                              fallback: 'Unassigned',
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Gift Type',
                            value: _displayRepresentativeValue(
                              data['gift_type'],
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Gift Date',
                            value: _displayRepresentativeValue(
                              data['gift_date'],
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Status',
                            value: _giftStatusLabel(data['status']),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Delivered',
                            value: data['delivered'] == true ? 'Yes' : 'No',
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Periodic',
                            value: data['is_periodic'] == true ? 'Yes' : 'No',
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Recurrence',
                            value: _giftRecurrenceLabel(data),
                          ),
                          if (data['is_periodic'] == true &&
                              (data['next_reminder_date']
                                      ?.toString()
                                      .trim()
                                      .isNotEmpty ??
                                  false)) ...[
                            const Divider(),
                            _AdminInfoRow(
                              label: 'Next Reminder Date',
                              value: data['next_reminder_date'].toString(),
                            ),
                          ],
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Notes',
                            value: _displayRepresentativeValue(data['notes']),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Created At',
                            value: _displayRepresentativeValue(
                              data['created_at'],
                            ),
                          ),
                          const Divider(),
                          _AdminInfoRow(
                            label: 'Updated At',
                            value: _displayRepresentativeValue(
                              data['updated_at'],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (canManage && data['delivered'] == false) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: working ? null : _markDelivered,
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Mark Delivered'),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

class GiftRecycleBinPage extends StatefulWidget {
  const GiftRecycleBinPage({super.key});

  @override
  State<GiftRecycleBinPage> createState() => _GiftRecycleBinPageState();
}

class _GiftRecycleBinPageState extends State<GiftRecycleBinPage> {
  late Future<List<Map<String, dynamic>>> _gifts;

  @override
  void initState() {
    super.initState();
    _gifts = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final response = await apiClient.get('/gifts/?trashed=true');
    if (response.statusCode != 200)
      throw Exception('Could not load recycle bin.');
    return _decodeApiList(
      _decodeApiJson(response.body),
      allowWrappedResults: true,
    );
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
    final response = await apiClient.patch(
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
    final response = await apiClient.delete('/gifts/$id/?permanent=true');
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
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: _gifts,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError)
          return Center(child: Text(snapshot.error.toString()));
        final gifts = snapshot.data ?? const <Map<String, dynamic>>[];
        if (gifts.isEmpty)
          return const Center(child: Text('Recycle bin is empty.'));
        return ListView.builder(
          itemCount: gifts.length,
          itemBuilder: (context, index) {
            final gift = gifts[index];
            final id = _asInt(gift['id']);
            return ListTile(
              title: Text(
                '${gift['gift_type'] ?? '-'} · ${gift['customer_name'] ?? '-'}',
              ),
              subtitle: Text('Cancelled · ${gift['gift_date'] ?? '-'}'),
              trailing: id == null
                  ? null
                  : Wrap(
                      children: [
                        TextButton(
                          onPressed: () => _restore(id),
                          child: const Text('Restore'),
                        ),
                        IconButton(
                          onPressed: () => _delete(id),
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

class AdminGiftFormPage extends StatefulWidget {
  final Map<String, dynamic>? gift;

  const AdminGiftFormPage({super.key, this.gift});

  @override
  State<AdminGiftFormPage> createState() => _AdminGiftFormPageState();
}

class _AdminGiftFormPageState extends State<AdminGiftFormPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController giftTypeController;
  late final TextEditingController giftDateController;
  late final TextEditingController notesController;
  List<Map<String, dynamic>> representatives = [],
      doctors = [],
      pharmacies = [];
  bool loading = true, saving = false;
  String? error;
  int? representativeId, customerId;
  String customerType = 'doctor';
  bool isPeriodic = false;
  String recurrence = 'none';

  bool get editing => widget.gift != null;

  @override
  void initState() {
    super.initState();
    final gift = widget.gift;
    giftTypeController = TextEditingController(
      text: gift?['gift_type']?.toString(),
    );
    giftDateController = TextEditingController(
      text: gift?['gift_date']?.toString() ?? _formatDate(DateTime.now()),
    );
    notesController = TextEditingController(text: gift?['notes']?.toString());
    representativeId = _asInt(gift?['representative']);
    customerType = gift?['customer_type']?.toString() == 'pharmacy'
        ? 'pharmacy'
        : 'doctor';
    customerId = customerType == 'doctor'
        ? _asInt(gift?['doctor'])
        : _asInt(gift?['pharmacy']);
    isPeriodic = gift?['is_periodic'] == true;
    recurrence = isPeriodic
        ? (gift?['recurrence_frequency']?.toString() ?? 'monthly')
        : 'none';
    _loadOptions();
  }

  String _formatDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<void> _loadOptions() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/representatives/'),
        apiClient.get('/doctors/'),
        apiClient.get('/pharmacies/'),
      ]);
      if (responses.any((response) => response.statusCode != 200)) {
        final failed = responses.firstWhere(
          (response) => response.statusCode != 200,
        );
        throw Exception(
          _apiErrorMessage(failed.body, 'Could not load gift form options.'),
        );
      }
      if (!mounted) return;
      setState(() {
        representatives = _decodeApiList(
          _decodeApiJson(responses[0].body),
          allowWrappedResults: true,
        );
        doctors = _decodeApiList(
          _decodeApiJson(responses[1].body),
          allowWrappedResults: true,
        );
        pharmacies = _decodeApiList(
          _decodeApiJson(responses[2].body),
          allowWrappedResults: true,
        );
        loading = false;
        error = null;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = _exceptionMessage(
          exception,
          'Could not load gift form options.',
        );
      });
    }
  }

  List<Map<String, dynamic>> get availableCustomers {
    final source = customerType == 'doctor' ? doctors : pharmacies;
    return source
        .where((item) => _asInt(item['representative']) == representativeId)
        .toList();
  }

  void _clearInvalidCustomer() {
    if (!availableCustomers.any((item) => _asInt(item['id']) == customerId)) {
      customerId = null;
    }
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(giftDateController.text) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected != null) giftDateController.text = _formatDate(selected);
  }

  Future<void> _save() async {
    if (!formKey.currentState!.validate()) return;
    if (representativeId == null || customerId == null) {
      setState(() => error = 'Representative and customer are required.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    final body = <String, dynamic>{
      'representative': representativeId,
      'doctor': customerType == 'doctor' ? customerId : null,
      'pharmacy': customerType == 'pharmacy' ? customerId : null,
      'gift_type': giftTypeController.text.trim(),
      'gift_date': giftDateController.text.trim(),
      'is_periodic': isPeriodic,
      'recurrence_frequency': isPeriodic ? recurrence : 'none',
      'notes': notesController.text.trim(),
      if (!editing) 'delivered': false,
    };
    try {
      final response = editing
          ? await apiClient.patch('/gifts/${widget.gift!['id']}/', body: body)
          : await apiClient.post('/gifts/', body: body);
      final expected = editing ? 200 : 201;
      if (response.statusCode != expected) {
        throw Exception(
          _apiErrorMessage(response.body, 'Could not save the gift.'),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = _exceptionMessage(exception, 'Could not save the gift.');
      });
    }
  }

  @override
  void dispose() {
    giftTypeController.dispose();
    giftDateController.dispose();
    notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit Gift' : 'Add Gift')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null && representatives.isEmpty
          ? _AdminGiftLoadError(message: error!, onRetry: _loadOptions)
          : Form(
              key: formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: representativeId,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: representatives
                        .where((rep) => _asInt(rep['id']) != null)
                        .map(
                          (rep) => DropdownMenuItem(
                            value: _asInt(rep['id'])!,
                            child: Text(_representativeDisplayName(rep)),
                          ),
                        )
                        .toList(),
                    onChanged: saving
                        ? null
                        : (value) => setState(() {
                            representativeId = value;
                            _clearInvalidCustomer();
                          }),
                    validator: (value) =>
                        value == null ? 'Representative is required' : null,
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'doctor', label: Text('Doctor')),
                      ButtonSegment(value: 'pharmacy', label: Text('Pharmacy')),
                    ],
                    selected: {customerType},
                    onSelectionChanged: saving
                        ? null
                        : (selection) => setState(() {
                            customerType = selection.first;
                            customerId = null;
                          }),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: customerId,
                    decoration: InputDecoration(
                      labelText: customerType == 'doctor'
                          ? 'Doctor'
                          : 'Pharmacy',
                      border: const OutlineInputBorder(),
                    ),
                    items: availableCustomers
                        .where((item) => _asInt(item['id']) != null)
                        .map(
                          (item) => DropdownMenuItem(
                            value: _asInt(item['id'])!,
                            child: Text(
                              _displayRepresentativeValue(item['name']),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: saving
                        ? null
                        : (value) => setState(() => customerId = value),
                    validator: (value) =>
                        value == null ? 'Customer is required' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: giftTypeController,
                    decoration: const InputDecoration(
                      labelText: 'Gift type',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Gift type is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: giftDateController,
                    readOnly: true,
                    onTap: saving ? null : _pickDate,
                    decoration: const InputDecoration(
                      labelText: 'Gift date',
                      prefixIcon: Icon(Icons.calendar_today_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        value == null || DateTime.tryParse(value) == null
                        ? 'Gift date is required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Periodic gift'),
                    value: isPeriodic,
                    onChanged: saving
                        ? null
                        : (value) => setState(() {
                            isPeriodic = value;
                            recurrence = value ? 'monthly' : 'none';
                          }),
                  ),
                  if (isPeriodic) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: recurrence,
                      decoration: const InputDecoration(
                        labelText: 'Recurrence',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'weekly',
                          child: Text('Weekly'),
                        ),
                        DropdownMenuItem(
                          value: 'monthly',
                          child: Text('Monthly'),
                        ),
                        DropdownMenuItem(
                          value: 'every_three_months',
                          child: Text('Every Three Months'),
                        ),
                        DropdownMenuItem(
                          value: 'every_four_months',
                          child: Text('Every 4 months'),
                        ),
                        DropdownMenuItem(
                          value: 'every_six_months',
                          child: Text('Every 6 months'),
                        ),
                        DropdownMenuItem(
                          value: 'yearly',
                          child: Text('Every year'),
                        ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) => setState(() => recurrence = value!),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: notesController,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: saving ? null : _save,
                    icon: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(saving ? 'Saving...' : 'Save Gift'),
                  ),
                ],
              ),
            ),
    );
  }
}

class AdminEntitiesPage extends StatefulWidget {
  final String role;
  const AdminEntitiesPage({super.key, required this.role});
  @override
  State<AdminEntitiesPage> createState() => _AdminEntitiesPageState();
}

class _AdminEntitiesPageState extends State<AdminEntitiesPage> {
  List<Map<String, dynamic>> entities = [], representatives = [], areas = [];
  int serverDoctorTotal = 0, serverPharmacyTotal = 0;
  bool loading = true;
  String? error;
  String type = 'All',
      support = 'All',
      search = '',
      operationalStatus = 'All',
      classification = 'All',
      governorate = 'All',
      withoutVisitDays = 'All',
      ordering = 'name';
  String draftSupport = 'All',
      draftOperationalStatus = 'All',
      draftGovernorate = 'All',
      draftWithoutVisitDays = 'All';
  String draftSpecialty = '',
      draftNonSupportiveReason = '',
      draftLastVisitFrom = '',
      draftLastVisitTo = '',
      draftCustomOverdue = '',
      draftReportStart = '',
      draftReportEnd = '',
      draftMinReports = '',
      draftMaxReports = '';
  String specialty = '',
      nonSupportiveReason = '',
      lastVisitFrom = '',
      lastVisitTo = '',
      customOverdue = '',
      reportStart = '',
      reportEnd = '',
      minReports = '',
      maxReports = '';
  bool? draftSocialInterest,
      draftHasPhone,
      draftHasAddress,
      draftHasLinked,
      draftNoVisitHistory;
  bool? socialInterest, hasPhone, hasAddress, hasLinked, noVisitHistory;
  Set<String> draftClassifications = {}, appliedClassifications = {};
  int get activeFilterCount => [
    type != 'All',
    support != 'All',
    operationalStatus != 'All',
    governorate != 'All',
    representativeIds.isNotEmpty,
    areaIds.isNotEmpty,
    appliedClassifications.isNotEmpty,
    withoutVisitDays != 'All',
    specialty.isNotEmpty,
    nonSupportiveReason.isNotEmpty,
    lastVisitFrom.isNotEmpty,
    lastVisitTo.isNotEmpty,
    customOverdue.isNotEmpty,
    reportStart.isNotEmpty,
    reportEnd.isNotEmpty,
    minReports.isNotEmpty,
    maxReports.isNotEmpty,
    socialInterest != null,
    hasPhone != null,
    hasAddress != null,
    hasLinked != null,
    noVisitHistory != null,
  ].where((v) => v).length;
  int? representativeId, areaId;
  Set<int> representativeIds = {}, areaIds = {};
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  int _loadGeneration = 0;
  bool showAdvancedFilters = false;
  bool get canCreate => widget.role == 'general_manager';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final query = <String>[
        'page=1',
        'page_size=100',
        if (normalizeSmartSearch(search).isNotEmpty)
          'search=${Uri.encodeQueryComponent(search.trim())}',
        if (support != 'All') 'is_supportive=${support == 'Supportive'}',
        if (operationalStatus != 'All')
          'operational_status=${Uri.encodeQueryComponent(operationalStatus)}',
        if (appliedClassifications.isNotEmpty)
          'classification=${Uri.encodeQueryComponent(appliedClassifications.join(','))}',
        if (representativeIds.isNotEmpty)
          'representative=${representativeIds.join(',')}',
        if (areaIds.isNotEmpty) 'area=${areaIds.join(',')}',
        if (governorate != 'All')
          'governorate=${Uri.encodeQueryComponent(governorate)}',
        if (withoutVisitDays != 'All' && customOverdue.isEmpty)
          'without_visit_days=$withoutVisitDays',
        if (customOverdue.isNotEmpty)
          'overdue_days=${Uri.encodeQueryComponent(customOverdue)}',
        if (specialty.isNotEmpty)
          'specialty=${Uri.encodeQueryComponent(specialty)}',
        if (nonSupportiveReason.isNotEmpty)
          'not_supportive_reason=${Uri.encodeQueryComponent(nonSupportiveReason)}',
        if (socialInterest != null)
          'interested_in_social_media=$socialInterest',
        if (hasPhone != null) 'has_phone=$hasPhone',
        if (hasAddress != null) 'has_address=$hasAddress',
        if (hasLinked != null) 'has_linked_customers=$hasLinked',
        if (noVisitHistory != null) 'no_visit_history=$noVisitHistory',
        if (lastVisitFrom.isNotEmpty)
          'last_visit_after=${Uri.encodeQueryComponent(lastVisitFrom)}',
        if (lastVisitTo.isNotEmpty)
          'last_visit_before=${Uri.encodeQueryComponent(lastVisitTo)}',
        if (reportStart.isNotEmpty)
          'report_start=${Uri.encodeQueryComponent(reportStart)}',
        if (reportEnd.isNotEmpty)
          'report_end=${Uri.encodeQueryComponent(reportEnd)}',
        if (minReports.isNotEmpty) 'min_report_count=$minReports',
        if (maxReports.isNotEmpty) 'max_report_count=$maxReports',
        if (ordering != 'name')
          'ordering=${Uri.encodeQueryComponent(ordering)}',
      ].join('&');
      final suffix = query.isEmpty ? '' : '?$query';
      final responses = await Future.wait([
        apiClient.get('/doctors/$suffix'),
        apiClient.get('/pharmacies/$suffix'),
        apiClient.get('/representatives/'),
        apiClient.get('/areas/'),
      ]);
      if (responses.any((r) => r.statusCode != 200)) throw Exception();
      final doctorPayload = _decodeApiJson(responses[0].body);
      final pharmacyPayload = _decodeApiJson(responses[1].body);
      final doctorMap = doctorPayload is Map
          ? Map<String, dynamic>.from(doctorPayload)
          : const <String, dynamic>{};
      final pharmacyMap = pharmacyPayload is Map
          ? Map<String, dynamic>.from(pharmacyPayload)
          : const <String, dynamic>{};
      final doctors = _decodeApiList(
        doctorPayload,
        allowWrappedResults: true,
      ).map((e) => {...e, '_entity_type': 'Doctor'});
      final pharmacies = _decodeApiList(
        pharmacyPayload,
        allowWrappedResults: true,
      ).map((e) => {...e, '_entity_type': 'Pharmacy'});
      final reps = _decodeApiList(
        _decodeApiJson(responses[2].body),
        allowWrappedResults: true,
      );
      final loadedAreas = _decodeApiList(
        _decodeApiJson(responses[3].body),
        allowWrappedResults: true,
      );
      for (final entity in [...doctors, ...pharmacies]) {
        if (_asInt(entity['id']) == null ||
            (entity['name']?.toString().trim().isEmpty ?? true)) {
          throw const ApiResponseFormatException();
        }
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        entities = [...doctors, ...pharmacies];
        serverDoctorTotal = _asInt(doctorMap['count']) ?? doctors.length;
        serverPharmacyTotal = _asInt(pharmacyMap['count']) ?? pharmacies.length;
        representatives = reps;
        areas = loadedAreas;
        if (representativeId != null &&
            !reps.any((r) => _asInt(r['id']) == representativeId)) {
          representativeId = null;
        }
        if (areaId != null &&
            !loadedAreas.any((area) => _asInt(area['id']) == areaId)) {
          areaId = null;
        }
        loading = false;
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          loading = false;
          error = 'Could not load doctors and pharmacies.';
        });
      }
    }
  }

  // Search and customer predicates are applied by the authorized server query.
  // Re-filtering a page locally can hide valid matches and disagree with count.
  List<Map<String, dynamic>> get filtered => entities
      .where((e) => type == 'All' || e['_entity_type'] == type)
      .toList();

  Widget _responsiveFilterRow({required List<Widget> children}) {
    final narrow =
        MediaQuery.sizeOf(context).width < 600 ||
        MediaQuery.textScalerOf(context).scale(14) > 20;
    if (!narrow) return Row(children: children);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final child in children)
          if (child is Expanded)
            child.child
          else if (child is SizedBox)
            const SizedBox(height: 8)
          else
            child,
      ],
    );
  }

  Future<void> _add() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AddAdminEntityPage()),
    );
    if (created == true && mounted) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Customer added successfully')),
        );
      }
    }
  }

  Future<void> _open(Map<String, dynamic> entity) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminEntityDetailsPage(
          entityType: entity['_entity_type'] as String,
          entityId: _asInt(entity['id'])!,
          role: widget.role,
        ),
      ),
    );
    if (!mounted) return;
    await _load();
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'deleted'
              ? 'Customer deleted successfully'
              : 'Customer updated successfully',
        ),
      ),
    );
  }

  Widget _boolFilterChip(
    String label,
    bool? value,
    ValueChanged<bool?> onChanged,
  ) => FilterChip(
    label: Text(value == null ? label : '$label: ${value ? 'Yes' : 'No'}'),
    selected: value != null,
    onSelected: (selected) => onChanged(selected ? true : null),
  );

  Future<void> _chooseCustomerIds({required bool representativesChoice}) async {
    final source = representativesChoice ? representatives : areas;
    final selected = <int>{
      ...(representativesChoice ? representativeIds : areaIds),
    };
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(representativesChoice ? 'Representatives' : 'Areas'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: source.map((item) {
                final id = _asInt(item['id']);
                if (id == null) return const SizedBox.shrink();
                final label = representativesChoice
                    ? _representativeDisplayName(item)
                    : (item['name']?.toString() ?? '-');
                return CheckboxListTile(
                  value: selected.contains(id),
                  title: Text(label),
                  onChanged: (value) => setDialogState(
                    () =>
                        value == true ? selected.add(id) : selected.remove(id),
                  ),
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                setState(() {
                  if (representativesChoice) {
                    representativeIds = {...selected};
                    representativeId = selected.length == 1
                        ? selected.first
                        : null;
                  } else {
                    areaIds = {...selected};
                    areaId = selected.length == 1 ? selected.first : null;
                  }
                });
                Navigator.pop(dialogContext);
                _load();
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = filtered;
    final availableGovernorates =
        areas
            .map((area) => area['governorate']?.toString())
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Doctors & Pharmacies'),
        actions: [
          if (canCreate)
            IconButton(
              onPressed: _add,
              icon: const Icon(Icons.add),
              tooltip: 'Add Doctor or Pharmacy',
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          key: const ValueKey('management-customer-results'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              key: const ValueKey('management-search'),
              controller: _searchController,
              decoration: const InputDecoration(
                labelText: 'Search',
                hintText: 'Name, area, representative, phone or address',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) {
                ++_loadGeneration;
                setState(() => search = v);
                _searchDebounce?.cancel();
                _searchDebounce = Timer(
                  const Duration(milliseconds: 300),
                  _load,
                );
              },
            ),
            Text(
              '${type == 'Doctor'
                  ? serverDoctorTotal
                  : type == 'Pharmacy'
                  ? serverPharmacyTotal
                  : serverDoctorTotal + serverPharmacyTotal} Results',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            SizedBox(
              height: 4,
              child: loading ? const LinearProgressIndicator() : null,
            ),
            if (error != null) ...[
              Text(error!),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () =>
                    setState(() => showAdvancedFilters = !showAdvancedFilters),
                icon: Icon(
                  showAdvancedFilters ? Icons.expand_less : Icons.tune,
                ),
                label: const Text('Advanced Filters'),
              ),
            ),
            if (showAdvancedFilters) ...[
              const Text(
                'Classification',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              Wrap(
                spacing: 8,
                children: ['A+', 'A', 'B', 'C', 'UNRATED']
                    .map(
                      (value) => FilterChip(
                        label: Text(value == 'UNRATED' ? 'Unrated' : value),
                        selected: draftClassifications.contains(value),
                        onSelected: (selected) => setState(
                          () => selected
                              ? draftClassifications.add(value)
                              : draftClassifications.remove(value),
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                itemHeight: null,
                initialValue: draftWithoutVisitDays,
                decoration: const InputDecoration(
                  labelText: 'No qualifying visit for',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'All',
                    child: Text('Any visit history'),
                  ),
                  DropdownMenuItem(value: '7', child: Text('7+ days')),
                  DropdownMenuItem(value: '14', child: Text('14+ days')),
                  DropdownMenuItem(value: '21', child: Text('21+ days')),
                  DropdownMenuItem(value: '30', child: Text('30+ days')),
                  DropdownMenuItem(value: '60', child: Text('60+ days')),
                  DropdownMenuItem(value: '90', child: Text('90+ days')),
                ],
                onChanged: (v) {
                  setState(() => draftWithoutVisitDays = v ?? 'All');
                },
              ),
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Custom overdue days',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                onChanged: (v) => draftCustomOverdue = v.trim(),
              ),
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Doctor specialty',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => draftSpecialty = v.trim(),
              ),
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Non-supportive reason',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => draftNonSupportiveReason = v.trim(),
              ),
              _responsiveFilterRow(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Last visit from',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => draftLastVisitFrom = v.trim(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Last visit to',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => draftLastVisitTo = v.trim(),
                    ),
                  ),
                ],
              ),
              _responsiveFilterRow(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Report date from',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => draftReportStart = v.trim(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Report date to',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => draftReportEnd = v.trim(),
                    ),
                  ),
                ],
              ),
              _responsiveFilterRow(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Min reports',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                      onChanged: (v) => draftMinReports = v.trim(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Max reports',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                      onChanged: (v) => draftMaxReports = v.trim(),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  _boolFilterChip(
                    'Social interest',
                    draftSocialInterest,
                    (v) => setState(() => draftSocialInterest = v),
                  ),
                  _boolFilterChip(
                    'Phone present',
                    draftHasPhone,
                    (v) => setState(() => draftHasPhone = v),
                  ),
                  _boolFilterChip(
                    'Address present',
                    draftHasAddress,
                    (v) => setState(() => draftHasAddress = v),
                  ),
                  _boolFilterChip(
                    'Linked customer',
                    draftHasLinked,
                    (v) => setState(() => draftHasLinked = v),
                  ),
                  _boolFilterChip(
                    'No qualifying history',
                    draftNoVisitHistory,
                    (v) => setState(() => draftNoVisitHistory = v),
                  ),
                ],
              ),
              _responsiveFilterRow(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        setState(() {
                          appliedClassifications = {...draftClassifications};
                          classification = appliedClassifications.isEmpty
                              ? 'All'
                              : appliedClassifications.first;
                          withoutVisitDays = draftWithoutVisitDays;
                          specialty = draftSpecialty;
                          nonSupportiveReason = draftNonSupportiveReason;
                          customOverdue = draftCustomOverdue;
                          lastVisitFrom = draftLastVisitFrom;
                          lastVisitTo = draftLastVisitTo;
                          reportStart = draftReportStart;
                          reportEnd = draftReportEnd;
                          minReports = draftMinReports;
                          maxReports = draftMaxReports;
                          socialInterest = draftSocialInterest;
                          hasPhone = draftHasPhone;
                          hasAddress = draftHasAddress;
                          hasLinked = draftHasLinked;
                          noVisitHistory = draftNoVisitHistory;
                        });
                        _load();
                      },
                      child: const Text('Apply Filters'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        setState(() {
                          draftClassifications.clear();
                          appliedClassifications.clear();
                          draftSupport = support = 'All';
                          draftOperationalStatus = operationalStatus = 'All';
                          draftGovernorate = governorate = 'All';
                          draftWithoutVisitDays = withoutVisitDays = 'All';
                          draftSpecialty = specialty = draftNonSupportiveReason = nonSupportiveReason = draftCustomOverdue = customOverdue = draftLastVisitFrom = lastVisitFrom =
                              draftLastVisitTo = lastVisitTo = draftReportStart = reportStart =
                                  draftReportEnd = reportEnd = draftMinReports =
                                      minReports = draftMaxReports = maxReports = '';
                          draftSocialInterest = socialInterest = draftHasPhone =
                              hasPhone = draftHasAddress = hasAddress =
                                  draftHasLinked = hasLinked =
                                      draftNoVisitHistory = noVisitHistory =
                                          null;
                        });
                        _load();
                      },
                      child: const Text('Reset Filters'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (activeFilterCount > 0)
              Wrap(
                spacing: 6,
                children: [
                  Chip(
                    label: Text('$activeFilterCount active filters'),
                    onDeleted: () {
                      setState(() {
                        appliedClassifications.clear();
                        classification = type = support = operationalStatus =
                            governorate = withoutVisitDays = 'All';
                        representativeId = areaId = null;
                        specialty = nonSupportiveReason = customOverdue =
                            lastVisitFrom = lastVisitTo = reportStart =
                                reportEnd = minReports = maxReports = '';
                        socialInterest = hasPhone = hasAddress = hasLinked =
                            noVisitHistory = null;
                        draftClassifications.clear();
                      });
                      _load();
                    },
                  ),
                  ...appliedClassifications.map(
                    (value) => Chip(
                      label: Text(value),
                      onDeleted: () {
                        setState(() => appliedClassifications.remove(value));
                        _load();
                      },
                    ),
                  ),
                  if (type != 'All')
                    Chip(
                      label: Text(type),
                      onDeleted: () => setState(() => type = 'All'),
                    ),
                  if (support != 'All')
                    Chip(
                      label: Text(support),
                      onDeleted: () => setState(() => support = 'All'),
                    ),
                  if (operationalStatus != 'All')
                    Chip(
                      label: Text(operationalStatus),
                      onDeleted: () =>
                          setState(() => operationalStatus = 'All'),
                    ),
                  if (governorate != 'All')
                    Chip(
                      label: Text(governorate),
                      onDeleted: () => setState(() => governorate = 'All'),
                    ),
                  if (representativeIds.isNotEmpty)
                    Chip(
                      label: Text(
                        '${representativeIds.length} representatives',
                      ),
                      onDeleted: () {
                        setState(() {
                          representativeIds.clear();
                          representativeId = null;
                        });
                        _load();
                      },
                    ),
                  if (areaIds.isNotEmpty)
                    Chip(
                      label: Text('${areaIds.length} areas'),
                      onDeleted: () {
                        setState(() {
                          areaIds.clear();
                          areaId = null;
                        });
                        _load();
                      },
                    ),
                  if (withoutVisitDays != 'All')
                    Chip(
                      label: Text('Overdue $withoutVisitDays days'),
                      onDeleted: () => setState(() => withoutVisitDays = 'All'),
                    ),
                  if (customOverdue.isNotEmpty)
                    Chip(
                      label: Text('Custom overdue $customOverdue'),
                      onDeleted: () => setState(() => customOverdue = ''),
                    ),
                  if (specialty.isNotEmpty)
                    Chip(
                      label: Text('Specialty: $specialty'),
                      onDeleted: () => setState(() => specialty = ''),
                    ),
                  if (nonSupportiveReason.isNotEmpty)
                    Chip(
                      label: Text('Reason: $nonSupportiveReason'),
                      onDeleted: () => setState(() => nonSupportiveReason = ''),
                    ),
                  if (lastVisitFrom.isNotEmpty || lastVisitTo.isNotEmpty)
                    Chip(
                      label: Text('Visit date range'),
                      onDeleted: () => setState(() {
                        lastVisitFrom = '';
                        lastVisitTo = '';
                      }),
                    ),
                  if (reportStart.isNotEmpty || reportEnd.isNotEmpty)
                    Chip(
                      label: Text('Report date range'),
                      onDeleted: () => setState(() {
                        reportStart = '';
                        reportEnd = '';
                      }),
                    ),
                  if (minReports.isNotEmpty || maxReports.isNotEmpty)
                    Chip(
                      label: Text('Report count'),
                      onDeleted: () => setState(() {
                        minReports = '';
                        maxReports = '';
                      }),
                    ),
                  if (socialInterest != null)
                    Chip(
                      label: Text(
                        'Social interest: ${socialInterest! ? 'Yes' : 'No'}',
                      ),
                      onDeleted: () => setState(() => socialInterest = null),
                    ),
                  if (hasPhone != null)
                    Chip(
                      label: Text(
                        'Phone: ${hasPhone! ? 'Present' : 'Missing'}',
                      ),
                      onDeleted: () => setState(() => hasPhone = null),
                    ),
                  if (hasAddress != null)
                    Chip(
                      label: Text(
                        'Address: ${hasAddress! ? 'Present' : 'Missing'}',
                      ),
                      onDeleted: () => setState(() => hasAddress = null),
                    ),
                  if (hasLinked != null)
                    Chip(
                      label: Text(
                        'Linked: ${hasLinked! ? 'Present' : 'Missing'}',
                      ),
                      onDeleted: () => setState(() => hasLinked = null),
                    ),
                  if (noVisitHistory != null)
                    Chip(
                      label: const Text('No qualifying history'),
                      onDeleted: () => setState(() => noVisitHistory = null),
                    ),
                ],
              ),
            SegmentedButton<String>(
              direction:
                  MediaQuery.sizeOf(context).width < 600 ||
                      MediaQuery.textScalerOf(context).scale(14) > 20
                  ? Axis.vertical
                  : Axis.horizontal,
              segments: const [
                ButtonSegment(value: 'All', label: Text('All')),
                ButtonSegment(value: 'Doctor', label: Text('Doctors')),
                ButtonSegment(value: 'Pharmacy', label: Text('Pharmacies')),
              ],
              selected: {type},
              onSelectionChanged: (v) => setState(() => type = v.first),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              direction:
                  MediaQuery.sizeOf(context).width < 600 ||
                      MediaQuery.textScalerOf(context).scale(14) > 20
                  ? Axis.vertical
                  : Axis.horizontal,
              segments: const [
                ButtonSegment(value: 'All', label: Text('All Status')),
                ButtonSegment(value: 'Supportive', label: Text('Supportive')),
                ButtonSegment(
                  value: 'Not Supportive',
                  label: Text('Not Supportive'),
                ),
              ],
              selected: {support},
              onSelectionChanged: (v) {
                setState(() => support = v.first);
                _load();
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              isExpanded: true,
              itemHeight: null,
              initialValue: representativeId,
              decoration: const InputDecoration(
                labelText: 'Representative',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('All Representatives'),
                ),
                ...representatives
                    .where(
                      (rep) =>
                          governorate == 'All' ||
                          rep['governorate'] == governorate,
                    )
                    .map(
                      (r) => DropdownMenuItem<int?>(
                        value: _asInt(r['id']),
                        child: Text(_representativeDisplayName(r)),
                      ),
                    ),
              ],
              onChanged: (v) {
                setState(() {
                  representativeId = v;
                  representativeIds = v == null ? {} : {v};
                });
                _load();
              },
            ),
            OutlinedButton.icon(
              onPressed: () => _chooseCustomerIds(representativesChoice: true),
              icon: const Icon(Icons.people_outline),
              label: Text(
                'Select representatives (${representativeIds.length})',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              isExpanded: true,
              itemHeight: null,
              initialValue: areaId,

              decoration: const InputDecoration(
                labelText: 'Area',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('All Areas'),
                ),
                ...areas
                    .where(
                      (area) =>
                          governorate == 'All' ||
                          area['governorate'] == governorate,
                    )
                    .map(
                      (area) => DropdownMenuItem<int?>(
                        value: _asInt(area['id']),
                        child: Text(area['name']?.toString() ?? '-'),
                      ),
                    ),
              ],
              onChanged: (v) {
                setState(() {
                  areaId = v;
                  areaIds = v == null ? {} : {v};
                });
                _load();
              },
            ),
            OutlinedButton.icon(
              onPressed: () => _chooseCustomerIds(representativesChoice: false),
              icon: const Icon(Icons.map_outlined),
              label: Text('Select areas (${areaIds.length})'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              itemHeight: null,
              initialValue: governorate,

              decoration: const InputDecoration(
                labelText: 'Governorate',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(
                  value: 'All',
                  child: Text('All Governorates'),
                ),
                ...availableGovernorates.map(
                  (value) => DropdownMenuItem(value: value, child: Text(value)),
                ),
              ],
              onChanged: (v) {
                setState(() => governorate = v ?? 'All');
                _load();
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              itemHeight: null,
              initialValue: operationalStatus,

              decoration: const InputDecoration(
                labelText: 'Operational status',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(value: 'All', child: Text('All')),
                ...operationalStatusValues.map(
                  (status) => DropdownMenuItem(
                    value: status,
                    child: Text(operationalStatusLabel(status)),
                  ),
                ),
              ],
              onChanged: (v) {
                setState(() => operationalStatus = v ?? 'All');
                _load();
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () {
                  setState(() {
                    search = '';
                    _searchController.clear();
                    type = 'All';
                    support = 'All';
                    classification = 'All';
                    operationalStatus = 'All';
                    representativeId = null;
                    areaId = null;
                    representativeIds.clear();
                    areaIds.clear();
                    governorate = 'All';
                    withoutVisitDays = 'All';
                    appliedClassifications.clear();
                    specialty = nonSupportiveReason = customOverdue =
                        lastVisitFrom = lastVisitTo = reportStart = reportEnd =
                            minReports = maxReports = '';
                    socialInterest = hasPhone = hasAddress = hasLinked =
                        noVisitHistory = null;
                  });
                  _load();
                },
                icon: const Icon(Icons.clear_all),
                label: const Text('Reset all filters'),
              ),
            ),
            const SizedBox(height: 20),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: ordering,
              isExpanded: true,
              itemHeight: null,
              decoration: const InputDecoration(
                labelText: 'Sort by',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'name', child: Text('Name A–Z')),
                DropdownMenuItem(value: '-name', child: Text('Name Z–A')),
                DropdownMenuItem(
                  value: 'rating',
                  child: Text('Classification'),
                ),
                DropdownMenuItem(
                  value: '-_last_qualifying_visit',
                  child: Text('Last visit newest'),
                ),
                DropdownMenuItem(
                  value: '_last_qualifying_visit',
                  child: Text('Last visit oldest'),
                ),
                DropdownMenuItem(
                  value: '-_qualifying_report_count',
                  child: Text('Most qualifying reports'),
                ),
              ],
              onChanged: (v) {
                setState(() => ordering = v ?? 'name');
                _load();
              },
            ),
            if (items.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('No results found')),
                ),
              )
            else
              ...items.map(
                (e) => AdminEntityCard(entity: e, onTap: () => _open(e)),
              ),
          ],
        ),
      ),
    );
  }
}

class AdminEntityCard extends StatelessWidget {
  final Map<String, dynamic> entity;
  final VoidCallback onTap;
  const AdminEntityCard({super.key, required this.entity, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final doctor = entity['_entity_type'] == 'Doctor';
    final detail = doctor ? entity['specialty'] : entity['pharmacist_name'];
    final rep = entity['representative_name']?.toString().trim() ?? '';
    final area = entity['area_name']?.toString().trim() ?? '';
    final clinicHours = _optionalStoredText(
      doctor ? entity['clinic_hours'] : null,
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.all(16),
        leading: CircleAvatar(
          child: Icon(
            doctor
                ? Icons.medical_services_outlined
                : Icons.local_pharmacy_outlined,
          ),
        ),
        title: Text(
          entity['name'].toString(),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          [
            doctor ? 'Doctor' : 'Pharmacy',
            if (detail?.toString().trim().isNotEmpty == true) detail.toString(),
            area.isEmpty ? 'Not provided' : area,
            rep.isEmpty ? 'Unassigned' : rep,
            if (clinicHours != null) 'Clinic hours: $clinicHours',
            'Rating: ${ratingDisplayLabel(_entityValue(entity['rating']))}',
            'Status: ${operationalStatusLabel(entity['operational_status'])}',
            _supportStatusLabel(entity['is_supportive']),
          ].join(' • '),
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      ),
    );
  }
}

class AdminEntityDetailsPage extends StatefulWidget {
  final String entityType, role;
  final int entityId;
  const AdminEntityDetailsPage({
    super.key,
    required this.entityType,
    required this.entityId,
    required this.role,
  });
  @override
  State<AdminEntityDetailsPage> createState() => _AdminEntityDetailsPageState();
}

class _AdminEntityDetailsPageState extends State<AdminEntityDetailsPage> {
  Map<String, dynamic>? entity;
  Future<List<CompletedVisitReport>>? _reports;

  ReportHistoryTarget get _reportTarget => doctor
      ? ReportHistoryTarget.doctor(
          id: widget.entityId,
          customerName: entity!['name'].toString(),
        )
      : ReportHistoryTarget.pharmacy(
          id: widget.entityId,
          customerName: entity!['name'].toString(),
        );

  void _refreshHistory() {
    if (!mounted) return;
    setState(() {
      _reports = _loadReports(
        doctorId: doctor ? widget.entityId : null,
        pharmacyId: doctor ? null : widget.entityId,
      );
      _reports!.ignore();
    });
    _managementReportRevision.value++;
  }

  Future<void> _openReport(CompletedVisitReport report) async {
    if (report.id == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminRecentReportDetailsPage(
          reportId: report.id!,
          onStateChanged: ({bool? isRead, bool? isBookmarked}) async {
            final response = await apiClient.patch(
              '/reports/${report.id}/state/',
              body: {'is_read': ?isRead, 'is_bookmarked': ?isBookmarked},
            );
            if (response.statusCode != 200) {
              throw Exception('Could not update report state.');
            }
            _managementReportRevision.value++;
          },
        ),
      ),
    );
  }

  bool loading = true, deleting = false, changed = false;
  String? error;
  bool get doctor => widget.entityType == 'Doctor';
  String get base => doctor ? 'doctors' : 'pharmacies';
  bool get canEdit =>
      widget.role == 'general_manager' || widget.role == 'manager';
  bool get canDelete =>
      widget.role == 'general_manager' || widget.role == 'manager';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await apiClient.get('/$base/${widget.entityId}/');
      if (response.statusCode != 200) throw Exception();
      final decoded = _decodeApiJson(response.body);
      if (decoded is! Map ||
          _asInt(decoded['id']) == null ||
          (decoded['name']?.toString().trim().isEmpty ?? true)) {
        throw const ApiResponseFormatException();
      }
      if (mounted) {
        setState(() {
          entity = _asApiMap(decoded);
          loading = false;
          _reports = _loadReports(
            doctorId: doctor ? widget.entityId : null,
            pharmacyId: doctor ? null : widget.entityId,
          );
          // The lazy customer list may mount the history card later.
          _reports!.ignore();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Could not load ${doctor ? 'doctor' : 'pharmacy'} details.';
        });
      }
    }
  }

  void _close() => Navigator.pop(context, changed ? 'updated' : null);
  Future<void> _edit() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            EditAdminEntityPage(entityType: widget.entityType, entity: entity!),
      ),
    );
    if (saved == true && mounted) {
      changed = true;
      await _load();
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${widget.entityType}?'),
        content: Text('Delete ${entity!['name']} permanently?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => deleting = true);
    try {
      final response = await apiClient.delete('/$base/${widget.entityId}/');
      if (response.statusCode != 204 && response.statusCode != 200) {
        throw Exception(_apiErrorMessage(response.body, 'Delete failed.'));
      }
      if (mounted) {
        Navigator.pop(context, 'deleted');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => deleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_exceptionMessage(e, 'Delete failed.'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.entityType} Details'),
        leading: IconButton(
          onPressed: _close,
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          if (canEdit && entity != null)
            IconButton(
              onPressed: deleting ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit ${widget.entityType}',
            ),
          if (canDelete && entity != null)
            IconButton(
              onPressed: deleting ? null : _delete,
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete ${widget.entityType}',
            ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error!),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : _details(),
    );
  }

  Widget _details() {
    final e = entity!;
    final relatedPharmacies = ((e['related_pharmacies'] as List?) ?? const [])
        .map((raw) => _asApiMap(raw))
        .where((pharmacy) => pharmacy['id'] != null)
        .toList();
    final rows = <MapEntry<String, String>>[
      MapEntry('Name', _entityValue(e['name'])),
      if (doctor)
        MapEntry('Specialty', _entityValue(e['specialty']))
      else
        MapEntry('Pharmacist Name', _entityValue(e['pharmacist_name'])),
      MapEntry('Phone', _entityValue(e['phone'])),
      MapEntry('Rating', ratingDisplayLabel(_entityValue(e['rating']))),
      MapEntry(
        'Operational status',
        operationalStatusLabel(e['operational_status']),
      ),
      if (_optionalStoredText(e['operational_status_note']) != null)
        MapEntry('Status note', e['operational_status_note'].toString()),
      MapEntry('Area', _entityValue(e['area_name'])),
      if (doctor)
        if (_optionalStoredText(e['clinic_hours']) != null)
          MapEntry('Clinic hours', e['clinic_hours'].toString()),
      MapEntry('Address', _entityValue(e['address'])),
      MapEntry(
        'Representative',
        e['representative'] == null
            ? 'Unassigned'
            : _entityValue(e['representative_name']),
      ),
      MapEntry('Supportive', _supportStatusLabel(e['is_supportive'])),
      MapEntry(
        'Social Media Interest',
        e['interested_in_social_media'] == true
            ? 'Interested'
            : 'Not interested',
      ),
      if (e['is_supportive'] == false)
        MapEntry('Reason', _entityValue(e['not_supportive_reason'])),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  _AdminInfoRow(label: rows[i].key, value: rows[i].value),
                  if (i < rows.length - 1) const Divider(),
                ],
              ],
            ),
         ),
       ),
        if (_reports != null && canEdit)
          LatestReportsCard(
            title: 'Visit Reports',
            reports: _reports!,
            target: _reportTarget,
            client: apiClient,
            onOpenReport: _openReport,
            onReportsChanged: _refreshHistory,
            onViewAll: () async {
              await Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => ReportHistoryPage(
                    target: _reportTarget,
                    onOpenReport: _openReport,
                    onReportReadStateChanged: (_) =>
                        _managementReportRevision.value++,
                  ),
                ),
              );
              _refreshHistory();
            },
          ),
        if (doctor && relatedPharmacies.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Nearest Pharmacies',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < relatedPharmacies.length; i++) ...[
                    Text(_entityValue(relatedPharmacies[i]['name'])),
                    if (i < relatedPharmacies.length - 1) const Divider(),
                  ],
                ],
              ),
            ),
          ),
        ],
       ],
    );
  }
}

class RepresentativeEntityEditPage extends StatefulWidget {
  final String entityType;
  final int? doctorId;
  final int? pharmacyId;

  const RepresentativeEntityEditPage({
    super.key,
    required this.entityType,
    this.doctorId,
    this.pharmacyId,
  });

  @override
  State<RepresentativeEntityEditPage> createState() =>
      _RepresentativeEntityEditPageState();
}

class _RepresentativeEntityEditPageState
    extends State<RepresentativeEntityEditPage> {
  late Future<Map<String, dynamic>> _entity;

  @override
  void initState() {
    super.initState();
    final base = widget.entityType == 'Doctor' ? 'doctors' : 'pharmacies';
    final id = widget.doctorId ?? widget.pharmacyId;
    _entity = apiClient.get('/$base/$id/').then((response) {
      if (response.statusCode != 200) throw Exception();
      return _decodeApiMap(response.body);
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _entity,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return Scaffold(
          appBar: AppBar(title: Text('Edit ${widget.entityType}')),
          body: const Center(child: Text('Could not load customer details.')),
        );
      }
      return _AdminEntityFormPage(
        entityType: widget.entityType,
        entity: snapshot.data,
        representativeOnly: true,
      );
    },
  );
}

class AddAdminEntityPage extends StatelessWidget {
  const AddAdminEntityPage({super.key});
  @override
  Widget build(BuildContext context) => const _AdminEntityFormPage();
}

class EditAdminEntityPage extends StatelessWidget {
  final String entityType;
  final Map<String, dynamic> entity;
  final bool representativeOnly;
  const EditAdminEntityPage({
    super.key,
    required this.entityType,
    required this.entity,
    this.representativeOnly = false,
  });
  @override
  Widget build(BuildContext context) => _AdminEntityFormPage(
    entityType: entityType,
    entity: entity,
    representativeOnly: representativeOnly,
  );
}

class _AdminEntityFormPage extends StatefulWidget {
  final String? entityType;
  final Map<String, dynamic>? entity;
  final bool representativeOnly;
  const _AdminEntityFormPage({
    this.entityType,
    this.entity,
    this.representativeOnly = false,
  });
  @override
  State<_AdminEntityFormPage> createState() => _AdminEntityFormPageState();
}

class _AdminEntityFormPageState extends State<_AdminEntityFormPage> {
  final key = GlobalKey<FormState>();
  late final TextEditingController name,
      secondary,
      phone,
      address,
      clinicHours,
       locationNotes,
       reason,
       areaName,
       pharmacySearch,
       operationalStatusNote;
  String type = 'Doctor', rating = 'A', operationalStatus = 'ACTIVE';
  int? areaId, representativeId, nearestPharmacyId;
  int? doctorProfileId;
  int? originalDoctorProfileId;
  bool? supportive;
  bool social = false, loading = true, saving = false;
  bool sharedLocation = false;
  String? loadError, saveError;
  List<Map<String, dynamic>> representatives = [],
      areas = [],
      pharmacies = [],
      doctorProfiles = [];
  final List<int> selectedNearestPharmacyIds = [];
  bool get editing => widget.entity != null;
  bool get doctor => type == 'Doctor';

  bool _selectedNearestPharmacyIdsContains(int? id) =>
      id != null && selectedNearestPharmacyIds.contains(id);

  String get base => doctor ? 'doctors' : 'pharmacies';
  @override
  void initState() {
    super.initState();
    final e = widget.entity;
    type = widget.entityType ?? 'Doctor';
    name = TextEditingController(text: e?['name']?.toString());
    dynamic secondaryValue;
    if (type == 'Doctor') {
      secondaryValue = e?['specialty'];
    } else {
      secondaryValue = e?['pharmacist_name'];
    }
    secondary = TextEditingController(text: secondaryValue?.toString());
    phone = TextEditingController(text: e?['phone']?.toString());
    address = TextEditingController(text: e?['address']?.toString());
    clinicHours = TextEditingController(text: e?['clinic_hours']?.toString());
    locationNotes = TextEditingController(
      text: e?['location_notes']?.toString(),
    );
    reason = TextEditingController(
      text: e?['not_supportive_reason']?.toString(),
    );
    areaName = TextEditingController(text: e?['area_name']?.toString());
    pharmacySearch = TextEditingController();
    operationalStatusNote = TextEditingController(
      text: e?['operational_status_note']?.toString(),
    );
    rating = e?['rating']?.toString() ?? 'A';
    if (operationalStatusValues.contains(e?['operational_status'])) {
      operationalStatus = e!['operational_status'].toString();
    }
    areaId = _asInt(e?['area']);
    doctorProfileId = _asInt(e?['doctor_profile']);
    originalDoctorProfileId = doctorProfileId;
    sharedLocation = doctorProfileId != null;
    representativeId = _asInt(e?['representative']);
    nearestPharmacyId = _asInt(e?['nearest_pharmacy']);
    final related = (e?['related_pharmacies'] as List?) ?? const [];
    selectedNearestPharmacyIds.addAll(
      related.map((raw) => _asInt(_asApiMap(raw)['id'])).whereType<int>(),
    );
    if (selectedNearestPharmacyIds.isEmpty && nearestPharmacyId != null) {
      selectedNearestPharmacyIds.add(nearestPharmacyId!);
    }
    supportive = _supportStatusValue(e?['is_supportive']);
    social = e?['interested_in_social_media'] == true;
    _loadOptions();
  }

  @override
  void dispose() {
    name.dispose();
    secondary.dispose();
    phone.dispose();
    address.dispose();
    clinicHours.dispose();
    locationNotes.dispose();
    reason.dispose();
    areaName.dispose();
    pharmacySearch.dispose();
    operationalStatusNote.dispose();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() {
      loading = true;
      loadError = null;
    });
    try {
      final calls = [
        if (!widget.representativeOnly) apiClient.get('/representatives/'),
        areaReferenceDataCache.load(apiClient),
        if (doctor) apiClient.get('/pharmacies/'),
        if (doctor) apiClient.get('/doctor-profiles/'),
      ];
      final responses = await Future.wait(calls);
      if (responses.whereType<http.Response>().any((r) => r.statusCode != 200))
        throw Exception();
      if (!mounted) return;
      setState(() {
        representatives = widget.representativeOnly
            ? []
            : _decodeApiList(
                _decodeApiJson((responses[0] as http.Response).body),
                allowWrappedResults: true,
              );
        areas = List<Map<String, dynamic>>.from(
          responses[widget.representativeOnly ? 0 : 1]
              as List<Map<String, dynamic>>,
        );
        pharmacies = doctor
            ? _decodeApiList(
                _decodeApiJson(
                  (responses[widget.representativeOnly ? 1 : 2]
                          as http.Response)
                      .body,
                ),
                allowWrappedResults: true,
              )
            : [];
        final profileResponse = doctor ? responses.last as http.Response : null;
        doctorProfiles = profileResponse == null
            ? []
            : _decodeApiList(
                _decodeApiJson(profileResponse.body),
                allowWrappedResults: true,
              );
        loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          loadError = 'Could not load form options.';
        });
      }
    }
  }

  Future<void> _save() async {
    if (!key.currentState!.validate() || saving) return;
    if (doctor &&
        editing &&
        doctorProfileId != null &&
        doctorProfileId != originalDoctorProfileId) {
      final confirmed =
          await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Link doctor location to shared profile?'),
              content: const Text(
                'This links the current doctor location to the selected shared profile. Existing representative, reports, gifts, events, nearest pharmacies, clinic hours, notes, and other location data will be preserved.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Link profile'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed) return;
    }
    setState(() {
      saving = true;
      saveError = null;
    });
    final body = <String, dynamic>{
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'rating': rating,
      'operational_status': operationalStatus,
      'operational_status_note': operationalStatusNote.text.trim(),
      if (areaId != null) 'area': areaId,
      if (areaId == null && areaName.text.trim().isNotEmpty)
        'area_name': areaName.text.trim(),
      'address': address.text.trim(),
      if (doctor) 'clinic_hours': clinicHours.text.trim(),
      if (doctor) 'location_notes': locationNotes.text.trim(),
      if (doctor) 'doctor_profile': sharedLocation ? doctorProfileId : null,
      if (!widget.representativeOnly) 'representative': representativeId,
      'is_supportive': supportive,
      'interested_in_social_media': social,
      'not_supportive_reason': supportive == true ? null : reason.text.trim(),
    };
    if (doctor) {
      body['specialty'] = secondary.text.trim();
      body['related_pharmacy_ids'] = selectedNearestPharmacyIds
          .toSet()
          .toList();
      // Keep the legacy field aligned for older clients/imported records.
      body['nearest_pharmacy'] = selectedNearestPharmacyIds.isEmpty
          ? null
          : selectedNearestPharmacyIds.first;
    } else {
      body['pharmacist_name'] = secondary.text.trim();
    }
    try {
      final response = editing
          ? await apiClient.patch('/$base/${widget.entity!['id']}/', body: body)
          : await apiClient.post('/$base/', body: body);
      if (response.statusCode != (editing ? 200 : 201)) {
        throw Exception(
          _apiErrorMessage(
            response.body,
            'Could not save ${doctor ? 'doctor' : 'pharmacy'}.',
          ),
        );
      }
      if (mounted) {
        areaReferenceDataCache.invalidate();
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          saveError = _exceptionMessage(
            e,
            'Could not save ${doctor ? 'doctor' : 'pharmacy'}. '
            'Check the area and required fields, then try again.',
          );
        });
      }
    }
  }

  Widget field(
    TextEditingController c,
    String label, {
    bool required = false,
    int lines = 1,
    int? maxLength,
  }) => TextFormField(
    controller: c,
    maxLines: lines,
    maxLength: maxLength,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
    validator: (v) => required && (v == null || v.trim().isEmpty)
        ? '$label is required'
        : null,
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${editing ? 'Edit' : 'Add'} $type')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : loadError != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(loadError!),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _loadOptions,
                  child: const Text('Retry'),
                ),
              ],
            ),
          )
        : Form(
            key: key,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!editing) ...[
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'Doctor', label: Text('Doctor')),
                      ButtonSegment(value: 'Pharmacy', label: Text('Pharmacy')),
                    ],
                    selected: {type},
                    onSelectionChanged: (v) {
                      setState(() => type = v.first);
                      _loadOptions();
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                field(name, 'Name', required: true),
                const SizedBox(height: 16),
                field(secondary, doctor ? 'Specialty' : 'Pharmacist name'),
                const SizedBox(height: 16),
                field(phone, 'Phone', maxLength: kCustomerPhoneMaxLength),
                const SizedBox(height: 16),
                if (doctor) ...[
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('Independent doctor'),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Works at another location'),
                      ),
                    ],
                    selected: {sharedLocation},
                    onSelectionChanged: (v) => setState(() {
                      sharedLocation = v.first;
                      if (!sharedLocation) doctorProfileId = null;
                    }),
                  ),
                  if (sharedLocation) ...[
                    const SizedBox(height: 12),
                    Autocomplete<Map<String, dynamic>>(
                      initialValue: TextEditingValue(
                        text:
                            widget.entity?['doctor_profile_name']?.toString() ??
                            '',
                      ),
                      displayStringForOption: (p) =>
                          p['name']?.toString() ?? '',
                      optionsBuilder: (value) {
                        final q = value.text.trim().toLowerCase();
                        return doctorProfiles.where(
                          (p) =>
                              q.isEmpty ||
                              (p['name']?.toString().toLowerCase().contains(
                                    q,
                                  ) ??
                                  false),
                        );
                      },
                      onSelected: (p) =>
                          setState(() => doctorProfileId = _asInt(p['id'])),
                      fieldViewBuilder:
                          (context, controller, focusNode, onSubmitted) =>
                              TextFormField(
                        controller: controller,
                        focusNode: focusNode,
                                decoration: const InputDecoration(
                                  labelText: 'Search shared doctor',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (_) => doctorProfileId == null
                                    ? 'Select an existing shared doctor'
                                    : null,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  field(clinicHours, 'Clinic hours (this location)', lines: 2),
                  const SizedBox(height: 16),
                  field(locationNotes, 'Location notes', lines: 3),
                  const SizedBox(height: 16),
                ],
                DropdownButtonFormField<String>(
                  initialValue: rating,
                  decoration: const InputDecoration(
                    labelText: 'Rating',
                    border: OutlineInputBorder(),
                  ),
                   items: const ['A+', 'A', 'B', 'C', 'UNRATED']
                      .map(
                        (v) => DropdownMenuItem(
                          value: v,
                          child: Text(v == 'UNRATED' ? 'غير مقيّم' : v),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => rating = v);
                  },
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: operationalStatus,
                  decoration: const InputDecoration(
                    labelText: 'Operational status',
                    border: OutlineInputBorder(),
                  ),
                  items: operationalStatusValues
                      .map(
                        (v) => DropdownMenuItem(
                            value: v,
                            child: Text(operationalStatusLabel(v)),
                        ),
                      )
                      .toList(),
                  onChanged: saving
                      ? null
                      : (v) =>
                            setState(() => operationalStatus = v ?? 'ACTIVE'),
                ),
                const SizedBox(height: 16),
                field(operationalStatusNote, 'Status note', lines: 2),
                const SizedBox(height: 16),
                Autocomplete<String>(
                  initialValue: TextEditingValue(text: areaName.text),
                  optionsBuilder: (value) {
                    final query = value.text.trim().toLowerCase();
                    return areas
                        .map((a) => a['name']?.toString() ?? '')
                        .where(
                          (name) =>
                              query.isEmpty ||
                              name.toLowerCase().contains(query),
                        );
                  },
                  onSelected: (value) {
                    areaName.text = value;
                    Map<String, dynamic>? found;
                    for (final area in areas) {
                      if (area['name']?.toString() == value) {
                        found = area;
                        break;
                      }
                    }
                    areaId = found == null ? null : _asInt(found['id']);
                  },
                  fieldViewBuilder:
                      (context, controller, focusNode, onFieldSubmitted) {
                        controller.text = areaName.text;
                        controller.selection = TextSelection.collapsed(
                          offset: controller.text.length,
                        );
                        controller.addListener(() {
                          areaName.text = controller.text;
                          if (!areas.any(
                            (a) => a['name']?.toString() == controller.text,
                          ))
                            areaId = null;
                        });
                        return TextFormField(
                          controller: controller,
                          focusNode: focusNode,
                          decoration: const InputDecoration(
                            labelText: 'Area',
                            border: OutlineInputBorder(),
                            hintText: 'Search or type a new area',
                          ),
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Area is required'
                              : null,
                        );
                      },
                ),
                /*
                  decoration: const InputDecoration(
                    labelText: 'Area',
                    border: OutlineInputBorder(),
                  ),
                  items: areas
                      .map(
                        (a) => DropdownMenuItem(
                          value: _asInt(a['id']),
                          child: Text(a['name']?.toString() ?? ''),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => areaId = v,
                  validator: (v) => v == null ? 'Area is required' : null,
                ),*/
                const SizedBox(height: 16),
                field(address, 'Address'),
                const SizedBox(height: 16),
                if (!widget.representativeOnly) ...[
                  DropdownButtonFormField<int>(
                    initialValue:
                        representatives.any(
                          (r) => _asInt(r['id']) == representativeId,
                        )
                        ? representativeId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: representatives
                        .map(
                          (r) => DropdownMenuItem(
                            value: _asInt(r['id']),
                            child: Text(_representativeDisplayName(r)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => representativeId = v,
                    validator: (v) =>
                        v == null ? 'Representative is required' : null,
                  ),
                ],
                if (doctor) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: pharmacySearch,
                    decoration: const InputDecoration(
                      labelText: 'Search nearest pharmacies (optional)',
                      hintText: 'Type a pharmacy name',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (selectedNearestPharmacyIds.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: selectedNearestPharmacyIds.map((id) {
                          Map<String, dynamic>? pharmacy;
                          for (final candidate in pharmacies) {
                            if (_asInt(candidate['id']) == id) {
                              pharmacy = candidate;
                              break;
                            }
                          }
                          return InputChip(
                            label: Text(
                              pharmacy?['name']?.toString() ?? 'Pharmacy $id',
                            ),
                            onDeleted: saving
                                ? null
                                : () => setState(() {
                                    selectedNearestPharmacyIds.remove(id);
                                    nearestPharmacyId =
                                        selectedNearestPharmacyIds.isEmpty
                                        ? null
                                        : selectedNearestPharmacyIds.first;
                                  }),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                  ...pharmacies
                      .where((p) {
                    final query = pharmacySearch.text.trim().toLowerCase();
                    return query.isNotEmpty &&
                            (p['name']?.toString().toLowerCase().contains(
                                  query,
                                ) ??
                                false) &&
                            !_selectedNearestPharmacyIdsContains(
                              _asInt(p['id']),
                            );
                      })
                      .map(
                    (p) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(p['name']?.toString() ?? ''),
                      subtitle: Text(p['area_name']?.toString() ?? ''),
                      trailing: IconButton(
                        tooltip: 'Add pharmacy',
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: saving
                            ? null
                            : () => setState(() {
                                final id = _asInt(p['id']);
                                if (id != null &&
                                        !_selectedNearestPharmacyIdsContains(
                                          id,
                                        )) {
                                  selectedNearestPharmacyIds.add(id);
                                  nearestPharmacyId = id;
                                  pharmacySearch.clear();
                                }
                              }),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _supportStatusSelection(supportive),
                  decoration: const InputDecoration(
                    labelText: 'Support status',
                    border: OutlineInputBorder(),
                  ),
                  items: _supportStatusItems,
                  onChanged: saving
                      ? null
                      : (v) => setState(() {
                          supportive = _supportStatusValue(v);
                          if (supportive == true) reason.clear();
                        }),
                ),
                if (supportive == false) ...[
                  const SizedBox(height: 8),
                  field(
                    reason,
                    'Reason for not being supportive',
                    required: true,
                    lines: 3,
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Interested in social media'),
                  value: social,
                  onChanged: saving ? null : (v) => setState(() => social = v),
                ),
                if (doctor && editing && widget.entity?['id'] != null) ...[
                  const SizedBox(height: 12),
                  DoctorRelationshipsPanel(
                    doctorId: _asInt(widget.entity!['id'])!,
                  ),
                ],
                if (saveError != null)
                  Text(
                    saveError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  key: doctor ? const Key('doctor-save-button') : null,
                  onPressed: saving ? null : _save,
                  icon: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(saving ? 'Saving...' : 'Save $type'),
                ),
              ],
            ),
          ),
  );
}

String _entityValue(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? 'Not provided' : text;
}

String? _optionalStoredText(dynamic value) {
  final text = value?.toString();
  return text == null || text.trim().isEmpty ? null : text;
}

const _supportStatusItems = [
  DropdownMenuItem<String>(value: 'supportive', child: Text('Supportive')),
  DropdownMenuItem<String>(
    value: 'not_supportive',
    child: Text('Not supportive'),
  ),
  DropdownMenuItem<String>(
    value: 'not_specified',
    child: Text('Not specified'),
  ),
];

bool? _supportStatusValue(dynamic value) {
  if (value == true || value == 'supportive') return true;
  if (value == false || value == 'not_supportive') return false;
  return null;
}

String _supportStatusSelection(bool? value) {
  if (value == true) return 'supportive';
  if (value == false) return 'not_supportive';
  return 'not_specified';
}

String _supportStatusLabel(dynamic value) {
  if (value == true) return 'Supportive';
  if (value == false) return 'Not supportive';
  return 'Not specified';
}

class DraftReportsPage extends StatefulWidget {
  const DraftReportsPage({super.key});
  @override
  State<DraftReportsPage> createState() => _DraftReportsPageState();
}

class _DraftReportsPageState extends State<DraftReportsPage> {
  String searchText = '';
  late Future<List<Map<String, dynamic>>> _drafts;
  final Set<int> _deletedDraftIds = <int>{};

  @override
  void initState() {
    super.initState();
    _drafts = _loadDrafts();
  }

  Future<List<Map<String, dynamic>>> _loadDrafts() async {
    final response = await apiClient.get('/reports/drafts/');
    if (response.statusCode != 200) throw Exception();
    return _decodeApiListBody(response.body);
  }

  void _refresh() => setState(() => _drafts = _loadDrafts());

  Future<void> _deleteDraft(Map<String, dynamic> draft) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete draft?'),
        content: Text(
          'Delete the unfinished report for ${draft['customer_name'] ?? 'this customer'}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;
    final response = await apiClient.delete('/reports/${draft['id']}/');
    if (!mounted) return;
    if (response.statusCode == 204) {
      final id = _asInt(draft['id']);
      setState(() {
        if (id != null) _deletedDraftIds.add(id);
        _drafts = _loadDrafts();
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Draft deleted')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete the draft')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Draft Reports')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _drafts,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not load draft reports.'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              ),
            );
          }
          final query = normalizeSmartSearch(searchText);
          final drafts = (snapshot.data ?? []).where((draft) {
            final id = _asInt(draft['id']);
            if (id != null && _deletedDraftIds.contains(id)) return false;
            return smartSearchMatches([
              draft['customer_name'],
              draft['report'],
            ], query);
          }).toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Search drafts',
                  hintText: 'Doctor or pharmacy name',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => searchText = value),
              ),
              const SizedBox(height: 20),
              Text(
                '${drafts.length} Draft Reports',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              if (drafts.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(28),
                    child: Center(child: Text('No draft reports')),
                  ),
                ),
              ...drafts.map(
                (draft) => Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(16),
                    title: Text(draft['customer_name']?.toString() ?? '-'),
                    subtitle: Text(
                      '${draft['customer_type'] ?? ''} • ${draft['visit_date'] ?? '-'}\n'
                      '${draft['report'] ?? ''}\nUpdated: ${draft['updated_at'] ?? '-'}',
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: 'Delete Draft',
                      onPressed: () => _deleteDraft(draft),
                      icon: const Icon(Icons.delete_outline),
                    ),
                    onTap: () async {
                      final doctorId = _asInt(draft['doctor']);
                      final pharmacyId = _asInt(draft['pharmacy']);
                      if ((doctorId == null) == (pharmacyId == null)) return;
                      await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AddVisitReportPage(
                            doctorId: doctorId,
                            pharmacyId: pharmacyId,
                            customerName:
                                draft['customer_name']?.toString() ?? '-',
                            existingDraft: draft,
                          ),
                        ),
                      );
                      if (mounted) _refresh();
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
