import 'dart:async';
import 'dart:convert';

import 'core/api_client.dart';
import 'core/auth_storage.dart';

import 'package:flutter/material.dart';

class AppSession {
  static String? token;
  static Map<String, dynamic>? user;

  static void clear() {
    token = null;
    user = null;
  }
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

      final data = jsonDecode(response.body) as Map<String, dynamic>;

      final user = Map<String, dynamic>.from(data['user'] as Map);

      AppSession.token = token;
      AppSession.user = user;

      final role = user['role']?.toString() ?? 'unknown';

      final name = user['full_name']?.toString().trim().isNotEmpty == true
          ? user['full_name'].toString()
          : user['username'].toString();

      Widget nextPage;

      if (role == 'representative') {
        nextPage = DoctorListPage(representativeName: name);
      } else if (role == 'manager' || role == 'general_manager') {
        nextPage = AdminDashboardPage(role: role, signedInName: name);
      } else {
        await AuthStorage.deleteToken();
        apiClient.clearToken();
        AppSession.clear();

        nextPage = const LoginPage();
      }

      if (!mounted) return;

      setState(() {
        destination = nextPage;
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = 'Could not restore the login session.';
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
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
  runApp(const MedicalCrmApp());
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
    await apiClient.post('/auth/logout/');
  } catch (_) {
    // Continue with local logout even if the backend
    // cannot be reached.
  }

  try {
    await AuthStorage.deleteToken();
  } catch (_) {}

  apiClient.clearToken();
  AppSession.clear();

  if (!context.mounted) return;

  Navigator.pushAndRemoveUntil(
    context,
    MaterialPageRoute(builder: (_) => const LoginPage()),
    (route) => false,
  );
}

class MedicalCrmApp extends StatelessWidget {
  const MedicalCrmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Medical CRM',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal),
      home: const AuthGate(),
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

      final Map<String, dynamic> data =
          jsonDecode(response.body) as Map<String, dynamic>;

      if (response.statusCode != 200 || data['success'] != true) {
        if (!mounted) return;

        setState(() {
          errorMessage = data['message']?.toString() ?? 'Login failed';
        });

        return;
      }

      final String token = data['token'].toString();

      apiClient.token = token;
      await AuthStorage.saveToken(token);
      final Map<String, dynamic> user = data['user'] as Map<String, dynamic>;

      AppSession.token = token;
      AppSession.user = user;

      final String role = user['role']?.toString() ?? 'unknown';

      final String name =
          user['full_name']?.toString().trim().isNotEmpty == true
          ? user['full_name'].toString()
          : user['username'].toString();

      if (!mounted) return;

      if (role == 'representative') {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => DoctorListPage(representativeName: name),
          ),
        );

        return;
      }

      if (role == 'manager' || role == 'general_manager') {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => AdminDashboardPage(role: role, signedInName: name),
          ),
        );

        return;
      }

      setState(() {
        errorMessage = 'This account does not have a valid CRM role.';
      });
    } on FormatException {
      if (!mounted) return;

      setState(() {
        errorMessage = 'The server returned an invalid response.';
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
                      const Icon(Icons.medical_services, size: 60),

                      const SizedBox(height: 16),

                      const Text(
                        'Medical CRM',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                        ),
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
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['unread_count'] is! num) {
        throw const FormatException('Invalid unread count');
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
    final decoded = jsonDecode(response.body);
    if (decoded is! List) throw const FormatException('Expected a list');
    return decoded
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<void> _loadUnreadCount() async {
    try {
      final response = await apiClient.get('/notifications/unread-count/');
      if (response.statusCode != 200) throw Exception();
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['unread_count'] is! num) {
        throw const FormatException('Invalid unread count');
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
        final decoded = jsonDecode(responseBody);
        notification = Map<String, dynamic>.from(decoded as Map);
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
  String searchText = '';
  int selectedTab = 0;

  List<Map<String, dynamic>> apiDoctors = [];
  bool isLoadingDoctors = true;
  String? doctorsError;

  List<Map<String, dynamic>> apiPharmacies = [];
  bool isLoadingPharmacies = true;
  String? pharmaciesError;
  int? todayReportsCount;
  bool isLoadingTodayReports = true;

  @override
  void initState() {
    super.initState();
    _loadDoctors();
    _loadPharmacies();
    _loadTodayReportsCount();
  }

  Future<void> _loadTodayReportsCount() async {
    if (mounted) setState(() => isLoadingTodayReports = true);
    try {
      final response = await apiClient.get('/dashboard/today-reports/');
      if (response.statusCode != 200) throw Exception();
      final data = jsonDecode(response.body) as List<dynamic>;
      if (!mounted) return;
      setState(() {
        todayReportsCount = data.length;
        isLoadingTodayReports = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        todayReportsCount = null;
        isLoadingTodayReports = false;
      });
    }
  }

  Future<void> _loadDoctors() async {
    final token = AppSession.token;

    if (token == null) {
      setState(() {
        isLoadingDoctors = false;
        doctorsError = 'No login token found.';
      });
      return;
    }

    try {
      apiClient.token = token;

      final response = await apiClient.get('/doctors/');

      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          isLoadingDoctors = false;
          doctorsError = 'Failed to load doctors: ${response.statusCode}';
        });
        return;
      }

      final decoded = jsonDecode(response.body);

      final List<dynamic> data = decoded as List<dynamic>;

      setState(() {
        apiDoctors = data
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();

        isLoadingDoctors = false;
        doctorsError = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoadingDoctors = false;
        doctorsError = 'Could not connect to backend.';
      });
    }
  }

  Future<void> _loadPharmacies() async {
    final token = AppSession.token;

    if (token == null) {
      setState(() {
        isLoadingPharmacies = false;
        pharmaciesError = 'No login token found.';
      });
      return;
    }

    try {
      apiClient.token = token;

      final response = await apiClient.get('/pharmacies/');

      if (!mounted) return;

      if (response.statusCode != 200) {
        setState(() {
          isLoadingPharmacies = false;
          pharmaciesError = 'Failed to load pharmacies: ${response.statusCode}';
        });
        return;
      }

      final decoded = jsonDecode(response.body);
      final List<dynamic> data = decoded as List<dynamic>;

      setState(() {
        apiPharmacies = data
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();

        isLoadingPharmacies = false;
        pharmaciesError = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoadingPharmacies = false;
        pharmaciesError = 'Could not connect to backend.';
      });
    }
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

    final query = searchText.trim().toLowerCase();

    final filteredList = currentList
        .where(
          (item) =>
              (item['name']?.toString() ?? '').toLowerCase().contains(query),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Medical CRM • ${widget.representativeName}'),
        actions: [
          NotificationButton(
            role: 'representative',
            signedInName: widget.representativeName,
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
                case 'area':
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AreaVisitsPage()),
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
                value: 'area',
                child: ListTile(
                  leading: Icon(Icons.map_outlined),
                  title: Text('Area Visits'),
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
            if (isLoadingCurrentTab)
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
              },
            ),
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                leading: const Icon(Icons.today),
                title: const Text('Today Reports'),
                subtitle: const Text('Completed reports today'),
                trailing: isLoadingTodayReports
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        todayReportsCount?.toString() ?? '—',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TodayReportsPage()),
                  );
                  _loadTodayReportsCount();
                },
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              onChanged: (value) {
                setState(() {
                  searchText = value;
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
              child: ListView.separated(
                itemCount: filteredList.length,
                separatorBuilder: (_, __) => const Divider(),
                itemBuilder: (context, index) {
                  final item = filteredList[index];
                  final name = item['name']?.toString() ?? '';
                  final int? customerId = item['id'] as int?;

                  return ListTile(
                    title: Text(name),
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
                      _loadTodayReportsCount();
                    },
                  );
                },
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

  const PharmacistDetailsPage({
    super.key,
    this.pharmacyId,
    required this.pharmacistName,
  });

  @override
  State<PharmacistDetailsPage> createState() => _PharmacistDetailsPageState();
}

class _PharmacistDetailsPageState extends State<PharmacistDetailsPage> {
  late Future<Map<String, dynamic>> _pharmacyDetails;
  late Future<List<Map<String, dynamic>>> _reports;
  late Future<List<Map<String, dynamic>>> _gifts;

  @override
  void initState() {
    super.initState();
    _pharmacyDetails = _loadPharmacyDetails();
    _reports = _loadReports(pharmacyId: widget.pharmacyId);
    _gifts = _loadGifts(pharmacyId: widget.pharmacyId);
  }

  Future<Map<String, dynamic>> _loadPharmacyDetails() async {
    if (widget.pharmacyId == null) {
      throw Exception('Pharmacy ID is missing.');
    }

    final response = await apiClient.get('/pharmacies/${widget.pharmacyId}/');

    if (response.statusCode != 200) {
      throw Exception('Failed to load pharmacy: ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body);

    return Map<String, dynamic>.from(decoded as Map);
  }

  String _displayValue(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? '-' : text;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.pharmacistName)),
      body: ListView(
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

              final supportive = pharmacy['is_supportive'] == true
                  ? 'Yes'
                  : 'No';

              final socialMedia = pharmacy['interested_in_social_media'] == true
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
                    value: _displayValue(pharmacy['rating']),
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
                  _InfoRow(label: 'Social media interest', value: socialMedia),
                  _InfoRow(
                    label: 'Not supportive reason',
                    value: _displayValue(pharmacy['not_supportive_reason']),
                  ),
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
                        builder: (_) => EditPharmacistInfoPage(
                          pharmacyId: widget.pharmacyId,
                          pharmacistName: widget.pharmacistName,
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
          _ReportsCard(title: 'Reports', reports: _reports),
          const SizedBox(height: 16),
          _GiftsCard(
            gifts: _gifts,
            onChanged: () {
              setState(() {
                _gifts = _loadGifts(pharmacyId: widget.pharmacyId);
              });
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
                        _reports = _loadReports(pharmacyId: widget.pharmacyId);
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
                        _gifts = _loadGifts(pharmacyId: widget.pharmacyId);
                      });
                    }
                  },
            icon: const Icon(Icons.card_giftcard),
            label: const Text('Add Gift'),
          ),
        ],
      ),
    );
  }
}

class DoctorDetailsPage extends StatefulWidget {
  final int? doctorId;
  final String doctorName;

  const DoctorDetailsPage({super.key, this.doctorId, required this.doctorName});

  @override
  State<DoctorDetailsPage> createState() => _DoctorDetailsPageState();
}

class _DoctorDetailsPageState extends State<DoctorDetailsPage> {
  late Future<Map<String, dynamic>> _doctorDetails;
  late Future<List<Map<String, dynamic>>> _reports;
  late Future<List<Map<String, dynamic>>> _gifts;

  @override
  void initState() {
    super.initState();
    _doctorDetails = _loadDoctorDetails();
    _reports = _loadReports(doctorId: widget.doctorId);
    _gifts = _loadGifts(doctorId: widget.doctorId);
  }

  Future<Map<String, dynamic>> _loadDoctorDetails() async {
    if (widget.doctorId == null) {
      throw Exception('Doctor ID is missing.');
    }

    final response = await apiClient.get('/doctors/${widget.doctorId}/');

    if (response.statusCode != 200) {
      throw Exception('Failed to load doctor: ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body);

    return Map<String, dynamic>.from(decoded as Map);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.doctorName)),
      body: ListView(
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

              final supportive = doctor['is_supportive'] == true ? 'Yes' : 'No';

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
                    value: doctor['rating']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Area',
                    value: doctor['area_name']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Detailed address',
                    value: doctor['address']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Nearest pharmacy',
                    value: doctor['nearest_pharmacy_name']?.toString() ?? '-',
                  ),
                  _InfoRow(
                    label: 'Representative',
                    value: doctor['representative_name']?.toString() ?? '-',
                  ),
                  _InfoRow(label: 'Supportive', value: supportive),
                  _InfoRow(label: 'Social media interest', value: socialMedia),
                  _InfoRow(
                    label: 'Not supportive reason',
                    value: doctor['not_supportive_reason']?.toString() ?? '-',
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              final updated = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => EditDoctorInfoPage(
                    doctorId: widget.doctorId,
                    doctorName: widget.doctorName,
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
          _ReportsCard(title: 'Visit Reports', reports: _reports),
          const SizedBox(height: 16),
          _GiftsCard(
            gifts: _gifts,
            onChanged: () {
              setState(() {
                _gifts = _loadGifts(doctorId: widget.doctorId);
              });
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
                        _gifts = _loadGifts(doctorId: widget.doctorId);
                      });
                    }
                  },
            icon: const Icon(Icons.card_giftcard),
            label: const Text('Add Gift'),
          ),
        ],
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
    return (jsonDecode(response.body) as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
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
    final id = event['id'] as int?;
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
      final id = widget.existingEvent?['id'] as int?;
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
    return (jsonDecode(response.body) as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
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

Future<List<Map<String, dynamic>>> _loadReports({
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
  final decoded = jsonDecode(response.body) as List<dynamic>;
  return decoded
      .map((item) => Map<String, dynamic>.from(item as Map))
      .where((report) => report['is_draft'] == false)
      .toList();
}

class _ReportsCard extends StatelessWidget {
  final String title;
  final Future<List<Map<String, dynamic>>> reports;

  const _ReportsCard({required this.title, required this.reports});

  @override
  Widget build(BuildContext context) {
    return _InfoCard(
      title: title,
      children: [
        FutureBuilder<List<Map<String, dynamic>>>(
          future: reports,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return Text(
                'Could not load reports.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              );
            }
            final items = snapshot.data ?? [];
            if (items.isEmpty) return const Text('No completed reports yet.');
            return Column(
              children: items
                  .map(
                    (report) => _ReportItem(
                      customerName: report['customer_name']?.toString(),
                      date: report['visit_date']?.toString() ?? '-',
                      text: report['report']?.toString() ?? '',
                    ),
                  )
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}

Future<List<Map<String, dynamic>>> _loadGifts({
  int? doctorId,
  int? pharmacyId,
}) async {
  if (doctorId == null && pharmacyId == null) return [];
  final path = doctorId != null
      ? '/gifts/?doctor_id=$doctorId'
      : '/gifts/?pharmacy_id=$pharmacyId';
  final response = await apiClient.get(path);
  if (response.statusCode != 200) {
    throw Exception('Failed to load gifts: ${response.statusCode}');
  }
  return (jsonDecode(response.body) as List<dynamic>)
      .map((item) => Map<String, dynamic>.from(item as Map))
      .toList();
}

class _GiftsCard extends StatefulWidget {
  final Future<List<Map<String, dynamic>>> gifts;
  final VoidCallback onChanged;

  const _GiftsCard({required this.gifts, required this.onChanged});

  @override
  State<_GiftsCard> createState() => _GiftsCardState();
}

class _GiftsCardState extends State<_GiftsCard> {
  final Set<int> _deliveringIds = {};

  Future<void> _markDelivered(int id) async {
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
      widget.onChanged();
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
    return _InfoCard(
      title: 'Gifts',
      children: [
        FutureBuilder<List<Map<String, dynamic>>>(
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
            final gifts = snapshot.data ?? [];
            if (gifts.isEmpty) return const Text('No gifts yet.');
            return Column(
              children: gifts.map((gift) {
                final id = gift['id'] as int?;
                final delivered = gift['delivered'] == true;
                final periodic = gift['is_periodic'] == true;
                final status =
                    gift['status']?.toString() ??
                    (delivered ? 'completed' : 'upcoming');
                final notes = gift['notes']?.toString().trim() ?? '';
                final statusColor = status == 'completed'
                    ? Colors.green
                    : status == 'overdue'
                    ? Theme.of(context).colorScheme.error
                    : Colors.orange;
                final statusLabel = status.isEmpty
                    ? '-'
                    : '${status[0].toUpperCase()}${status.substring(1)}';
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              gift['gift_type']?.toString() ?? '-',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              color: statusColor,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text('Gift date: ${gift['gift_date'] ?? '-'}'),
                      if (periodic)
                        Text(
                          'Recurrence: ${gift['recurrence_display'] ?? gift['recurrence_frequency'] ?? '-'}',
                        ),
                      if (notes.isNotEmpty) Text('Notes: $notes'),
                      if (!delivered && id != null) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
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
                      const Divider(),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }
}

class _ReportItem extends StatelessWidget {
  final String? customerName;
  final String date;
  final String text;

  const _ReportItem({
    this.customerName,
    required this.date,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(date),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(text),
      ),
      trailing: const Icon(Icons.open_in_new),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ReportDetailsPage(
              customerName: customerName,
              date: date,
              reportText: text,
            ),
          ),
        );
      },
    );
  }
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

  const AddVisitReportPage({
    super.key,
    this.doctorId,
    this.pharmacyId,
    required this.customerName,
    this.existingDraft,
  }) : assert((doctorId == null) != (pharmacyId == null));

  @override
  State<AddVisitReportPage> createState() => _AddVisitReportPageState();
}

class _AddVisitReportPageState extends State<AddVisitReportPage> {
  late final TextEditingController dateController;
  late final TextEditingController reportController;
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

  @override
  void initState() {
    super.initState();

    final draft = widget.existingDraft;
    draftId = draft?['id'] as int?;
    dateController = TextEditingController(
      text: draft?['visit_date']?.toString() ?? _formatDate(DateTime.now()),
    );
    reportController = TextEditingController(
      text: draft?['report']?.toString() ?? '',
    );
    dateController.addListener(_handleChanged);
    reportController.addListener(_handleChanged);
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
    dateController.dispose();
    reportController.dispose();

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
      final response = draftId == null
          ? await apiClient.post('/reports/', body: _payload(isDraft: true))
          : await apiClient.patch(
              '/reports/$draftId/',
              body: _payload(isDraft: true),
            );
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('Save failed: ${response.statusCode}');
      }
      final saved = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      draftId = saved['id'] as int?;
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
      final response = draftId == null
          ? await apiClient.post('/reports/', body: _payload(isDraft: false))
          : await apiClient.patch(
              '/reports/$draftId/',
              body: _payload(isDraft: false),
            );
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('Submit failed: ${response.statusCode}');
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
          title: const Text('Add Visit Report'),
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
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            Text(
              widget.customerName,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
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
  bool supportive = false;
  bool socialMediaInterested = false;

  final phoneController = TextEditingController();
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

      final decoded = jsonDecode(response.body);
      final doctor = Map<String, dynamic>.from(decoded as Map);

      final backendRating = doctor['rating']?.toString();

      setState(() {
        if (backendRating == 'A+' ||
            backendRating == 'A' ||
            backendRating == 'B' ||
            backendRating == 'C') {
          rating = backendRating!;
        }

        supportive = doctor['is_supportive'] == true;

        socialMediaInterested = doctor['interested_in_social_media'] == true;

        phoneController.text = doctor['phone']?.toString() ?? '';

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

    if (!supportive && reason.isEmpty) {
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
          'rating': rating,
          'is_supportive': supportive,
          'interested_in_social_media': socialMediaInterested,
          'not_supportive_reason': supportive ? null : reason,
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
              decoration: const InputDecoration(
                labelText: 'Phone',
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
              ],
              onChanged: (value) {
                setState(() {
                  rating = value!;
                });
              },
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              value: supportive,
              onChanged: (value) {
                setState(() {
                  supportive = value;
                });
              },
              title: const Text('Supportive'),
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
    return (jsonDecode(response.body) as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  void _refresh() => setState(() => _reminders = _loadReminders());

  Future<void> _markDelivered(int id) async {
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
              final id = gift['id'] as int?;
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

class NotSupportiveDoctorsPage extends StatelessWidget {
  const NotSupportiveDoctorsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final doctors = const [
      {
        'name': 'د. محمد يوسف',
        'area': 'المزة',
        'reason': 'غير مقتنع بالمنتج حالياً',
      },
      {'name': 'د. رنا خالد', 'area': 'المالكي', 'reason': 'يدعم شركة منافسة'},
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Not Supportive Doctors')),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: doctors.length,
        separatorBuilder: (_, __) => const Divider(),
        itemBuilder: (context, index) {
          final doctor = doctors[index];

          return ListTile(
            leading: const Icon(Icons.person_off),
            title: Text(doctor['name']!),
            subtitle: Text('${doctor['area']} • ${doctor['reason']}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      DoctorDetailsPage(doctorName: doctor['name']!),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class AreaVisitsPage extends StatelessWidget {
  const AreaVisitsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final areas = const [
      {'area': 'المزة', 'visits': '18'},
      {'area': 'المالكي', 'visits': '12'},
      {'area': 'أبو رمانة', 'visits': '9'},
      {'area': 'البرامكة', 'visits': '6'},
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Area Visits This Month')),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: areas.length,
        separatorBuilder: (_, __) => const Divider(),
        itemBuilder: (context, index) {
          final area = areas[index];

          return ListTile(
            leading: const Icon(Icons.location_on),
            title: Text(area['area']!),
            trailing: Text(
              '${area['visits']} visits',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          );
        },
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
    return (jsonDecode(response.body) as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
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
            separatorBuilder: (_, __) => const Divider(),
            itemBuilder: (context, index) {
              final report = reports[index];
              final type = report['customer_type']?.toString() ?? '';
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
                    builder: (_) => ReportDetailsPage(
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
  bool supportive = true;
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

      final pharmacy = Map<String, dynamic>.from(
        jsonDecode(response.body) as Map,
      );
      final backendRating = pharmacy['rating']?.toString();

      setState(() {
        if (backendRating == 'A+' ||
            backendRating == 'A' ||
            backendRating == 'B' ||
            backendRating == 'C') {
          rating = backendRating!;
        }
        supportive = pharmacy['is_supportive'] == true;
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
    if (!supportive && reason.isEmpty) {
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
          'not_supportive_reason': supportive ? null : reason,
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
              ],
              onChanged: (value) {
                setState(() {
                  rating = value!;
                });
              },
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              value: supportive,
              onChanged: (value) {
                setState(() {
                  supportive = value;
                });
              },
              title: const Text('Supportive'),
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
    return (jsonDecode(response.body) as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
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
    final id = leave['id'] as int?;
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
              final id = leave['id'] as int?;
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
      final id = widget.existingLeave?['id'] as int?;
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

  // Temporary compatibility data for the still-mock-driven management pages.
  // Dashboard metrics do not depend on this list.
  List<String> get visibleRepresentativeNames {
    if (isGeneralManager) {
      return const ['Ahmad Ali', 'Omar Hassan', 'Khaled Mahmoud'];
    }

    if (signedInName == 'Manager Lina') {
      return const ['Khaled Mahmoud'];
    }

    return const ['Ahmad Ali', 'Omar Hassan'];
  }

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

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const FormatException('Invalid dashboard data');
      }

      final summary = Map<String, dynamic>.from(decoded);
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
        throw const FormatException('Incomplete dashboard data');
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
        title: const Text('Admin Dashboard'),
        actions: [
          NotificationButton(role: role, signedInName: signedInName),
          IconButton(
            tooltip: 'Logout',
            onPressed: () => confirmLogout(context),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: isLoadingDashboard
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
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 1.35,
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
                          builder: (_) => const AdminRecentReportsPage(),
                        ),
                      );
                    },
                  ),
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
    final query = searchText.trim().toLowerCase();
    if (query.isEmpty) return managers;

    return managers.where((manager) {
      return manager['full_name'].toString().toLowerCase().contains(query) ||
          manager['username'].toString().toLowerCase().contains(query) ||
          manager['email'].toString().toLowerCase().contains(query);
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
      final loadedProfiles = _decodeApiList(jsonDecode(responses[0].body));
      final loadedRepresentatives = _decodeApiList(
        jsonDecode(responses[1].body),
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
      final profile = jsonDecode(responses[0].body);
      if (profile is! Map) throw const FormatException();
      if (!mounted) return;
      setState(() {
        manager = Map<String, dynamic>.from(profile);
        representatives = _decodeApiList(jsonDecode(responses[1].body));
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
            'Reassign or unassign this manager’s representatives before deleting the account.',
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

String _representativeDisplayName(Map<String, dynamic> item) {
  final name = item['full_name']?.toString().trim() ?? '';
  return name.isEmpty ? item['username']?.toString() ?? 'Representative' : name;
}

class _LegacyManagerAccountDetailsPage extends StatefulWidget {
  final Map<String, dynamic> manager;
  final List<String> allRepresentatives;
  final Set<String> unavailableRepresentatives;

  const _LegacyManagerAccountDetailsPage({
    required this.manager,
    required this.allRepresentatives,
    required this.unavailableRepresentatives,
  });

  @override
  State<_LegacyManagerAccountDetailsPage> createState() =>
      _LegacyManagerAccountDetailsPageState();
}

class _LegacyManagerAccountDetailsPageState
    extends State<_LegacyManagerAccountDetailsPage> {
  late Map<String, dynamic> manager;
  bool wasUpdated = false;

  @override
  void initState() {
    super.initState();
    manager = Map<String, dynamic>.from(widget.manager);
    manager['representatives'] = List<String>.from(
      widget.manager['representatives'] as List,
    );
  }

  void _close() {
    Navigator.pop<Map<String, dynamic>>(context, wasUpdated ? manager : null);
  }

  Future<void> _edit() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => _LegacyManagerAccountFormPage(
          title: 'Edit Manager',
          manager: manager,
          allRepresentatives: widget.allRepresentatives,
          unavailableRepresentatives: widget.unavailableRepresentatives,
        ),
      ),
    );

    if (result == null || !mounted) return;
    setState(() {
      manager = result;
      wasUpdated = true;
    });
  }

  Future<void> _toggleActive() async {
    final currentlyActive = manager['isActive'] == true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(currentlyActive ? 'Disable Manager?' : 'Enable Manager?'),
        content: Text(
          currentlyActive
              ? 'This manager will not be able to sign in until the account is enabled again.'
              : 'This manager will be allowed to sign in again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(currentlyActive ? 'Disable' : 'Enable'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() {
      manager['isActive'] = !currentlyActive;
      wasUpdated = true;
    });
  }

  Future<void> _delete() async {
    final representatives = List<String>.from(
      manager['representatives'] as List,
    );
    if (representatives.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Reassign this manager’s representatives before deleting the account.',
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
          'Delete ${manager['name']} permanently? This action cannot be undone.',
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

    if (confirmed == true && mounted) {
      Navigator.pop<Map<String, dynamic>>(context, {'_deleted': true});
    }
  }

  @override
  Widget build(BuildContext context) {
    final representatives = List<String>.from(
      manager['representatives'] as List,
    );
    final isActive = manager['isActive'] == true;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Manager Account'),
          leading: IconButton(
            onPressed: _close,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            IconButton(
              tooltip: 'Edit Manager',
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 34,
                      child: Icon(
                        isActive
                            ? Icons.supervisor_account_outlined
                            : Icons.person_off_outlined,
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      manager['name'].toString(),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Chip(label: Text(isActive ? 'Active' : 'Disabled')),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    _AdminInfoRow(
                      label: 'Username',
                      value: manager['username'].toString(),
                    ),
                    _AdminInfoRow(
                      label: 'Email',
                      value: manager['email'].toString(),
                    ),
                    _AdminInfoRow(
                      label: 'Phone',
                      value: manager['phone'].toString(),
                    ),
                    _AdminInfoRow(
                      label: 'Representatives',
                      value: '${representatives.length}',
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
            if (representatives.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: Text('No representatives assigned')),
                ),
              )
            else
              ...representatives.map(
                (name) => Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.badge_outlined),
                    ),
                    title: Text(name),
                  ),
                ),
              ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: _toggleActive,
              icon: Icon(
                isActive ? Icons.person_off_outlined : Icons.person_outline,
              ),
              label: Text(isActive ? 'Disable Account' : 'Enable Account'),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete Manager'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegacyManagerAccountFormPage extends StatefulWidget {
  final String title;
  final Map<String, dynamic>? manager;
  final List<String> allRepresentatives;
  final Set<String> unavailableRepresentatives;

  const _LegacyManagerAccountFormPage({
    required this.title,
    this.manager,
    required this.allRepresentatives,
    required this.unavailableRepresentatives,
  });

  @override
  State<_LegacyManagerAccountFormPage> createState() =>
      _LegacyManagerAccountFormPageState();
}

class _LegacyManagerAccountFormPageState
    extends State<_LegacyManagerAccountFormPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController nameController;
  late final TextEditingController usernameController;
  late final TextEditingController emailController;
  late final TextEditingController phoneController;
  late final TextEditingController passwordController;
  late Set<String> selectedRepresentatives;
  late bool isActive;

  bool get isEditing => widget.manager != null;

  @override
  void initState() {
    super.initState();
    final manager = widget.manager;
    nameController = TextEditingController(text: manager?['name']?.toString());
    usernameController = TextEditingController(
      text: manager?['username']?.toString(),
    );
    emailController = TextEditingController(
      text: manager?['email']?.toString(),
    );
    phoneController = TextEditingController(
      text: manager?['phone']?.toString(),
    );
    passwordController = TextEditingController();
    selectedRepresentatives = manager == null
        ? <String>{}
        : List<String>.from(manager['representatives'] as List).toSet();
    isActive = manager?['isActive'] == true || manager == null;
  }

  @override
  void dispose() {
    nameController.dispose();
    usernameController.dispose();
    emailController.dispose();
    phoneController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void _save() {
    if (!formKey.currentState!.validate()) return;

    Navigator.pop<Map<String, dynamic>>(context, {
      'name': nameController.text.trim(),
      'username': usernameController.text.trim(),
      'email': emailController.text.trim(),
      'phone': phoneController.text.trim(),
      'isActive': isActive,
      'representatives': selectedRepresentatives.toList(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Manager Name',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Manager name is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: usernameController,
              decoration: const InputDecoration(
                labelText: 'Username',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Username is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return 'Email is required';
                if (!text.contains('@')) return 'Enter a valid email';
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Phone is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: passwordController,
              obscureText: true,
              decoration: InputDecoration(
                labelText: isEditing
                    ? 'New Password (optional)'
                    : 'Temporary Password',
                border: const OutlineInputBorder(),
              ),
              validator: (value) {
                if (!isEditing && (value == null || value.trim().isEmpty)) {
                  return 'Temporary password is required';
                }
                if (value != null && value.isNotEmpty && value.length < 4) {
                  return 'Password must contain at least 4 characters';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Account Active'),
              subtitle: const Text('Disabled accounts cannot sign in'),
              value: isActive,
              onChanged: (value) => setState(() => isActive = value),
            ),
            const SizedBox(height: 12),
            const Text(
              'Assign Representatives',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text('A representative can belong to only one manager.'),
            const SizedBox(height: 8),
            ...widget.allRepresentatives.map((representative) {
              final unavailable = widget.unavailableRepresentatives.contains(
                representative,
              );
              final selected = selectedRepresentatives.contains(representative);

              return CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(representative),
                subtitle: unavailable && !selected
                    ? const Text('Assigned to another manager')
                    : null,
                value: selected,
                onChanged: unavailable && !selected
                    ? null
                    : (value) {
                        setState(() {
                          if (value == true) {
                            selectedRepresentatives.add(representative);
                          } else {
                            selectedRepresentatives.remove(representative);
                          }
                        });
                      },
              );
            }),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save_outlined),
              label: Text(isEditing ? 'Save Changes' : 'Create Manager'),
            ),
          ],
        ),
      ),
    );
  }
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
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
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

List<Map<String, dynamic>> _decodeApiList(dynamic decoded) {
  final data = decoded is Map ? decoded['results'] : decoded;
  if (data is! List) throw const FormatException('Expected a list response');
  return data.map((item) => Map<String, dynamic>.from(item as Map)).toList();
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '');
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
      final items = _decodeApiList(jsonDecode(response.body));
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
    final query = searchText.trim().toLowerCase();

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
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminRepresentativeDetailsPage(
          representativeId: representative['id'] as int,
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
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) throw const FormatException();
      if (!mounted) return;
      setState(() {
        representative = Map<String, dynamic>.from(decoded);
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
  List<Map<String, dynamic>> managers = [];
  List<Map<String, dynamic>> areas = [];
  int? selectedManagerId;
  int? selectedAreaId;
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
    selectedManagerId = _asInt(representative?['manager']);
    selectedAreaId = _asInt(representative?['area']);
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
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() {
      isLoadingOptions = true;
      optionsError = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/managers/'),
        apiClient.get('/areas/'),
      ]);
      if (responses.any((response) => response.statusCode != 200)) {
        throw Exception();
      }
      final managerItems = _decodeApiList(
        jsonDecode(responses[0].body),
      ).where((manager) => manager['role'] == 'manager').toList();
      final areaItems = _decodeApiList(jsonDecode(responses[1].body));
      if (!mounted) return;
      setState(() {
        managers = managerItems;
        areas = areaItems;
        isLoadingOptions = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoadingOptions = false;
        optionsError = 'Could not load managers and areas.';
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
      'area': selectedAreaId,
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
                      labelText: 'Manager',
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
                    validator: (value) =>
                        value == null ? 'Manager is required' : null,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue:
                        areas.any(
                          (area) => _asInt(area['id']) == selectedAreaId,
                        )
                        ? selectedAreaId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Assigned area',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      border: OutlineInputBorder(),
                    ),
                    items: areas
                        .map(
                          (area) => DropdownMenuItem<int>(
                            value: _asInt(area['id']),
                            child: Text(area['name']?.toString() ?? ''),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => selectedAreaId = value,
                    validator: (value) =>
                        value == null ? 'Area is required' : null,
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

  const _AdminInfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

class AdminMonthlySummaryPage extends StatefulWidget {
  const AdminMonthlySummaryPage({super.key});
  @override
  State<AdminMonthlySummaryPage> createState() =>
      _AdminMonthlySummaryPageState();
}

class _AdminMonthlySummaryPageState extends State<AdminMonthlySummaryPage> {
  static const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  late int selectedMonth, selectedYear, activeMonth, activeYear;
  int? selectedRepresentativeId;
  List<Map<String, dynamic>> results = [];
  bool loading = true;
  String? error;

  List<int> get years {
    final year = DateTime.now().year;
    return [for (var value = year - 5; value <= year + 1; value++) value];
  }

  List<Map<String, dynamic>> get displayed => selectedRepresentativeId == null
      ? results
      : results
            .where(
              (row) => row['representative_id'] == selectedRepresentativeId,
            )
            .toList();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    selectedMonth = now.month;
    selectedYear = now.year;
    activeMonth = now.month;
    activeYear = now.year;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final response = await apiClient.get(
        '/dashboard/monthly-reports/?year=$selectedYear&month=$selectedMonth',
      );
      if (response.statusCode != 200) throw Exception();
      final decoded = jsonDecode(response.body);
      if (decoded is! Map ||
          _asInt(decoded['year']) != selectedYear ||
          _asInt(decoded['month']) != selectedMonth ||
          decoded['results'] is! List) {
        throw const FormatException();
      }
      final loaded = (decoded['results'] as List).map((item) {
        final row = Map<String, dynamic>.from(item as Map);
        final id = _asInt(row['representative_id']);
        final completed = _asInt(row['completed_reports_count']);
        final drafts = _asInt(row['draft_reports_count']);
        if (id == null ||
            (row['representative_name']?.toString().trim().isEmpty ?? true) ||
            completed == null ||
            drafts == null) {
          throw const FormatException();
        }
        row['representative_id'] = id;
        row['completed_reports_count'] = completed;
        row['draft_reports_count'] = drafts;
        return row;
      }).toList();
      if (!mounted) return;
      setState(() {
        results = loaded;
        activeMonth = selectedMonth;
        activeYear = selectedYear;
        if (selectedRepresentativeId != null &&
            !results.any(
              (row) => row['representative_id'] == selectedRepresentativeId,
            )) {
          selectedRepresentativeId = null;
        }
        loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Could not load monthly summary.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = displayed;
    final completed = rows.fold<int>(
      0,
      (sum, row) => sum + (row['completed_reports_count'] as int),
    );
    final drafts = rows.fold<int>(
      0,
      (sum, row) => sum + (row['draft_reports_count'] as int),
    );
    final selectedName = selectedRepresentativeId == null
        ? 'All Representatives'
        : results
              .firstWhere(
                (row) => row['representative_id'] == selectedRepresentativeId,
              )['representative_name']
              .toString();
    return Scaffold(
      appBar: AppBar(title: const Text('Monthly Summary')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Period',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: selectedMonth,
                    decoration: const InputDecoration(
                      labelText: 'Month',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (var i = 0; i < months.length; i++)
                        DropdownMenuItem(value: i + 1, child: Text(months[i])),
                    ],
                    onChanged: loading
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => selectedMonth = value);
                            }
                          },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: selectedYear,
                    decoration: const InputDecoration(
                      labelText: 'Year',
                      border: OutlineInputBorder(),
                    ),
                    items: years
                        .map(
                          (year) => DropdownMenuItem(
                            value: year,
                            child: Text('$year'),
                          ),
                        )
                        .toList(),
                    onChanged: loading
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => selectedYear = value);
                            }
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: loading ? null : _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Load Summary'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              key: ValueKey(
                '$activeYear-$activeMonth-$selectedRepresentativeId',
              ),
              initialValue: selectedRepresentativeId,
              decoration: const InputDecoration(
                labelText: 'Representative',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('All Representatives'),
                ),
                ...results.map(
                  (row) => DropdownMenuItem<int?>(
                    value: row['representative_id'] as int,
                    child: Text(row['representative_name'].toString()),
                  ),
                ),
              ],
              onChanged: loading
                  ? null
                  : (value) => setState(() => selectedRepresentativeId = value),
            ),
            const SizedBox(height: 24),
            Text(
              '${months[activeMonth - 1]} $activeYear',
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              selectedName,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Text(error!),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _load,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else if (results.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('No representatives available')),
                ),
              )
            else ...[
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.3,
                children: [
                  AdminStatisticCard(
                    title: 'Completed Reports',
                    value: '$completed',
                    icon: Icons.task_alt_outlined,
                  ),
                  AdminStatisticCard(
                    title: 'Draft Reports',
                    value: '$drafts',
                    icon: Icons.edit_note_outlined,
                  ),
                  AdminStatisticCard(
                    title: 'Representatives',
                    value: '${rows.length}',
                    icon: Icons.groups_outlined,
                  ),
                  AdminStatisticCard(
                    title: 'Total Report Records',
                    value: '${completed + drafts}',
                    icon: Icons.description_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              const Text(
                'Representative Breakdown',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              ...rows.map((row) {
                final done = row['completed_reports_count'] as int;
                final draft = row['draft_reports_count'] as int;
                final manager = row['manager_name']?.toString().trim() ?? '';
                return Card(
                  key: ValueKey(row['representative_id']),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.badge_outlined),
                    ),
                    title: Text(
                      row['representative_name'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      [
                        if (manager.isNotEmpty) manager,
                        '$done completed',
                        '$draft draft',
                      ].join(' • '),
                    ),
                    trailing: Text(
                      '${done + draft}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

class AdminRecentReportsPage extends StatefulWidget {
  const AdminRecentReportsPage({super.key});

  @override
  State<AdminRecentReportsPage> createState() => _AdminRecentReportsPageState();
}

class _AdminRecentReportsPageState extends State<AdminRecentReportsPage> {
  List<Map<String, dynamic>> reports = [];
  List<Map<String, dynamic>> representatives = [];
  bool isLoading = true;
  String? errorMessage;
  String selectedType = 'All';
  int? selectedRepresentativeId;
  String searchText = '';

  @override
  void initState() {
    super.initState();
    _loadReports();
  }

  Future<void> _loadReports() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final responses = await Future.wait([
        apiClient.get('/reports/'),
        apiClient.get('/representatives/'),
      ]);
      if (responses.any((response) => response.statusCode != 200)) {
        throw Exception();
      }
      final loadedReports = _decodeApiList(jsonDecode(responses[0].body)).where(
        (row) {
          final id = _asInt(row['id']);
          final isDraft = row['is_draft'];
          final customerType = row['customer_type'];
          if (id == null || isDraft is! bool) throw const FormatException();
          if (customerType != null &&
              customerType != 'doctor' &&
              customerType != 'pharmacy') {
            throw const FormatException();
          }
          return !isDraft;
        },
      ).toList();
      final loadedRepresentatives = _decodeApiList(
        jsonDecode(responses[1].body),
      );
      if (!mounted) return;
      setState(() {
        reports = loadedReports;
        representatives = loadedRepresentatives;
        if (selectedRepresentativeId != null &&
            !representatives.any(
              (row) => _asInt(row['id']) == selectedRepresentativeId,
            )) {
          selectedRepresentativeId = null;
        }
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'Could not load recent reports.';
      });
    }
  }

  List<Map<String, dynamic>> get filteredReports {
    final query = searchText.trim().toLowerCase();
    return reports.where((report) {
      final matchesType =
          selectedType == 'All' ||
          (selectedType == 'Doctor'
              ? report['customer_type'] == 'doctor'
              : report['customer_type'] == 'pharmacy');
      final matchesRepresentative =
          selectedRepresentativeId == null ||
          _asInt(report['representative']) == selectedRepresentativeId;
      final searchable = [
        report['customer_name'],
        report['representative_name'],
        report['report'],
        report['visit_date'],
      ].map((value) => value?.toString().toLowerCase() ?? '').join(' ');
      return matchesType && matchesRepresentative && searchable.contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = filteredReports;
    return Scaffold(
      appBar: AppBar(title: const Text('Recent Reports')),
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
                    onPressed: _loadReports,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadReports,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search',
                      hintText: 'Customer, representative, report or date',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => searchText = value),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'All', label: Text('All')),
                      ButtonSegment(
                        value: 'Doctor',
                        label: Text('Doctors'),
                        icon: Icon(Icons.medical_services_outlined),
                      ),
                      ButtonSegment(
                        value: 'Pharmacy',
                        label: Text('Pharmacies'),
                        icon: Icon(Icons.local_pharmacy_outlined),
                      ),
                    ],
                    selected: {selectedType},
                    onSelectionChanged: (selection) =>
                        setState(() => selectedType = selection.first),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: selectedRepresentativeId,
                    decoration: const InputDecoration(
                      labelText: 'Representative',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All Representatives'),
                      ),
                      ...representatives.map(
                        (representative) => DropdownMenuItem<int?>(
                          value: _asInt(representative['id']),
                          child: Text(
                            _representativeDisplayName(representative),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setState(() => selectedRepresentativeId = value),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '${filtered.length} Reports',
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
                        child: Center(
                          child: Text('No submitted reports found'),
                        ),
                      ),
                    )
                  else
                    ...filtered.map(
                      (report) => _AdminRecentReportCard(
                        report: report,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AdminRecentReportDetailsPage(
                              reportId: _asInt(report['id'])!,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class _AdminRecentReportCard extends StatelessWidget {
  final Map<String, dynamic> report;
  final VoidCallback onTap;
  const _AdminRecentReportCard({required this.report, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final type = _reportType(report['customer_type']);
    final customer = report['customer_name']?.toString().trim() ?? '';
    final representative =
        report['representative_name']?.toString().trim() ?? '';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.all(16),
        leading: CircleAvatar(
          child: Icon(
            type == 'Doctor'
                ? Icons.medical_services_outlined
                : type == 'Pharmacy'
                ? Icons.local_pharmacy_outlined
                : Icons.description_outlined,
          ),
        ),
        title: Text(
          customer.isEmpty ? 'Unknown customer' : customer,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text(
              '$type • ${representative.isEmpty ? 'Unassigned' : representative}',
            ),
            Text(_reportValue(report['visit_date'])),
            const SizedBox(height: 6),
            Text(
              _reportValue(report['report']),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      ),
    );
  }
}

class AdminRecentReportDetailsPage extends StatefulWidget {
  final int reportId;
  const AdminRecentReportDetailsPage({super.key, required this.reportId});

  @override
  State<AdminRecentReportDetailsPage> createState() =>
      _AdminRecentReportDetailsPageState();
}

class _AdminRecentReportDetailsPageState
    extends State<AdminRecentReportDetailsPage> {
  Map<String, dynamic>? report;
  bool isLoading = true;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final response = await apiClient.get('/reports/${widget.reportId}/');
      if (response.statusCode != 200) throw Exception();
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || _asInt(decoded['id']) != widget.reportId) {
        throw const FormatException();
      }
      final customerType = decoded['customer_type'];
      if (customerType != null &&
          customerType != 'doctor' &&
          customerType != 'pharmacy') {
        throw const FormatException();
      }
      if (decoded['is_draft'] == true) {
        throw const _DraftReportException();
      }
      if (decoded['is_draft'] is! bool) throw const FormatException();
      if (!mounted) return;
      setState(() {
        report = Map<String, dynamic>.from(decoded);
        isLoading = false;
      });
    } on _DraftReportException {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'This is a draft report.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = 'Could not load report details.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report Details')),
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
                        ),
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
              ],
            ),
    );
  }
}

class _DraftReportException implements Exception {
  const _DraftReportException();
}

String _customerName(Map<String, dynamic> report) {
  final name = report['customer_name']?.toString().trim() ?? '';
  return name.isEmpty ? 'Unknown customer' : name;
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

class AdminReportCard extends StatelessWidget {
  final String representative;
  final String type;
  final String name;
  final String area;
  final String date;
  final String report;

  const AdminReportCard({
    super.key,
    required this.representative,
    required this.type,
    required this.name,
    required this.area,
    required this.date,
    required this.report,
  });

  @override
  Widget build(BuildContext context) {
    final isDoctor = type == 'Doctor';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AdminReportDetailsPage(
                representative: representative,
                type: type,
                name: name,
                area: area,
                date: date,
                report: report,
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                child: Icon(
                  isDoctor
                      ? Icons.medical_services_outlined
                      : Icons.local_pharmacy_outlined,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('$type • $area'),
                    const SizedBox(height: 4),
                    Text('Representative: $representative'),
                    const SizedBox(height: 4),
                    Text(date),
                    const SizedBox(height: 8),
                    Text(report, maxLines: 2, overflow: TextOverflow.ellipsis),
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

class AdminReportDetailsPage extends StatelessWidget {
  final String representative;
  final String type;
  final String name;
  final String area;
  final String date;
  final String report;

  const AdminReportDetailsPage({
    super.key,
    required this.representative,
    required this.type,
    required this.name,
    required this.area,
    required this.date,
    required this.report,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Report Details')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _AdminInfoRow(label: 'Representative', value: representative),
                  const Divider(),
                  _AdminInfoRow(label: 'Type', value: type),
                  const Divider(),
                  _AdminInfoRow(label: 'Name', value: name),
                  const Divider(),
                  _AdminInfoRow(label: 'Area', value: area),
                  const Divider(),
                  _AdminInfoRow(label: 'Date', value: date),
                ],
              ),
            ),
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
                report,
                style: const TextStyle(fontSize: 16, height: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
      final loadedLeaves = _decodeApiList(jsonDecode(responses[0].body));
      if (loadedLeaves.any((leave) => !_isValidAdminLeave(leave))) {
        throw const FormatException('Malformed leave response.');
      }
      final loadedRepresentatives = _decodeApiList(
        jsonDecode(responses[1].body),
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
        error = exception is FormatException
            ? 'The server returned invalid leave data.'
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
    final query = searchText.trim().toLowerCase();
    final filtered = leaves.where((leave) {
      final status = _adminLeaveStatus(leave);
      final matchesStatus =
          selectedStatus == 'All' || status == selectedStatus;
      final matchesRepresentative =
          representativeId == null ||
          _asInt(leave['representative']) == representativeId;
      final haystack = [
        leave['representative_name'],
        leave['reason'],
        leave['start_date'],
        leave['end_date'],
      ].whereType<Object>().join(' ').toLowerCase();
      return matchesStatus &&
          matchesRepresentative &&
          haystack.contains(query);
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
                    onChanged: (value) =>
                        setState(() => searchText = value),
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
                      ButtonSegment(
                        value: 'Upcoming',
                        label: Text('Upcoming'),
                      ),
                      ButtonSegment(
                        value: 'Previous',
                        label: Text('Previous'),
                      ),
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

class _AdminLiveLeaveDetailsPageState
    extends State<AdminLiveLeaveDetailsPage> {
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
      final data = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      if (_asInt(data['id']) != widget.leaveId ||
          !_isValidAdminLeave(data)) {
        throw const FormatException('Malformed leave response.');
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
        error = exception is FormatException
            ? 'The server returned invalid leave data.'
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
          content: Text(_exceptionMessage(exception, 'Could not delete leave.')),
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
      final loaded = _decodeApiList(jsonDecode(response.body));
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
        error = _exceptionMessage(
          exception,
          'Could not load representatives.',
        );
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
          ? _AdminLeaveLoadError(
              message: error!,
              onRetry: _loadRepresentatives,
            )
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
                    onTap: saving
                        ? null
                        : () => _pickDate(startDateController),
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

class _LegacyAdminLeavesPage extends StatefulWidget {
  final List<String> visibleRepresentativeNames;
  final bool canManage;
  const _LegacyAdminLeavesPage({
    required this.visibleRepresentativeNames,
    required this.canManage,
  });

  @override
  State<_LegacyAdminLeavesPage> createState() =>
      _LegacyAdminLeavesPageState();
}

class _LegacyAdminLeavesPageState extends State<_LegacyAdminLeavesPage> {
  String selectedStatus = 'All';
  String searchText = '';

  final List<Map<String, String>> leaves = [
    {
      'representative': 'Ahmad Ali',
      'startDate': '2026-07-25',
      'endDate': '2026-07-27',
      'reason': 'Personal leave',
      'status': 'Current',
    },
    {
      'representative': 'Omar Hassan',
      'startDate': '2026-08-02',
      'endDate': '2026-08-05',
      'reason': 'Family leave',
      'status': 'Upcoming',
    },
    {
      'representative': 'Khaled Mahmoud',
      'startDate': '2026-07-10',
      'endDate': '2026-07-12',
      'reason': 'Medical leave',
      'status': 'Previous',
    },
  ];

  Future<void> _addLeave() async {
    final newLeave = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(builder: (_) => const _LegacyAddEditAdminLeavePage()),
    );

    if (newLeave == null || !mounted) return;

    setState(() {
      leaves.add(newLeave);
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${newLeave['representative']} leave added successfully'),
      ),
    );
  }

  Future<void> _openLeaveDetails(Map<String, String> leave) async {
    final result = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => _LegacyAdminLeaveDetailsPage(
          leave: Map<String, String>.from(leave),
          canManage: widget.canManage,
        ),
      ),
    );

    if (result == null || !mounted) return;

    final originalIndex = leaves.indexOf(leave);
    if (originalIndex == -1) return;

    final wasDeleted = result['_deleted'] == 'true';

    setState(() {
      if (wasDeleted) {
        leaves.removeAt(originalIndex);
      } else {
        leaves[originalIndex] = result;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          wasDeleted
              ? '${leave['representative']} leave deleted successfully'
              : '${result['representative']} leave updated successfully',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = searchText.trim().toLowerCase();

    final filteredLeaves = leaves.where((leave) {
      final matchesStatus =
          selectedStatus == 'All' || leave['status'] == selectedStatus;

      final matchesSearch =
          leave['representative']!.toLowerCase().contains(query) ||
          leave['reason']!.toLowerCase().contains(query);

      return widget.visibleRepresentativeNames.contains(
            leave['representative'],
          ) &&
          matchesStatus &&
          matchesSearch;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Representative Leaves'),
        actions: [
          if (widget.canManage)
            IconButton(
              tooltip: 'Add Leave',
              onPressed: _addLeave,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search',
              hintText: 'Representative or reason',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              setState(() {
                searchText = value;
              });
            },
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
            onSelectionChanged: (selection) {
              setState(() {
                selectedStatus = selection.first;
              });
            },
          ),

          const SizedBox(height: 20),

          Text(
            '${filteredLeaves.length} Leave Records',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 12),

          if (filteredLeaves.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No leave records found')),
              ),
            ),

          ...filteredLeaves.map(
            (leave) => _LegacyAdminLeaveCard(
              representative: leave['representative']!,
              startDate: leave['startDate']!,
              endDate: leave['endDate']!,
              reason: leave['reason']!,
              status: leave['status']!,
              onTap: () => _openLeaveDetails(leave),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegacyAdminLeaveCard extends StatelessWidget {
  final String representative;
  final String startDate;
  final String endDate;
  final String reason;
  final String status;
  final VoidCallback onTap;

  const _LegacyAdminLeaveCard({
    required this.representative,
    required this.startDate,
    required this.endDate,
    required this.reason,
    required this.status,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    IconData statusIcon;

    if (status == 'Current') {
      statusIcon = Icons.beach_access;
    } else if (status == 'Upcoming') {
      statusIcon = Icons.schedule;
    } else {
      statusIcon = Icons.history;
    }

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
              CircleAvatar(child: Icon(statusIcon)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      representative,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('Status: $status'),
                    const SizedBox(height: 4),
                    Text('From: $startDate'),
                    const SizedBox(height: 4),
                    Text('To: $endDate'),
                    const SizedBox(height: 8),
                    Text(
                      'Reason: $reason',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(height: 1.4),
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

class _LegacyAdminLeaveDetailsPage extends StatefulWidget {
  final Map<String, String> leave;
  final bool canManage;

  const _LegacyAdminLeaveDetailsPage({
    required this.leave,
    required this.canManage,
  });

  @override
  State<_LegacyAdminLeaveDetailsPage> createState() =>
      _LegacyAdminLeaveDetailsPageState();
}

class _LegacyAdminLeaveDetailsPageState
    extends State<_LegacyAdminLeaveDetailsPage> {
  late Map<String, String> leave;
  bool wasUpdated = false;

  @override
  void initState() {
    super.initState();
    leave = Map<String, String>.from(widget.leave);
  }

  void _closePage() {
    if (wasUpdated) {
      Navigator.pop<Map<String, String>>(context, leave);
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _editLeave() async {
    final updatedLeave = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => _LegacyAddEditAdminLeavePage(
          existingLeave: Map<String, String>.from(leave),
        ),
      ),
    );

    if (updatedLeave == null || !mounted) return;

    setState(() {
      leave = updatedLeave;
      wasUpdated = true;
    });
  }

  Future<void> _deleteLeave() async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Leave?'),
          content: Text(
            'Delete the leave record for "${leave['representative']}"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    Navigator.pop<Map<String, String>>(context, {'_deleted': 'true', ...leave});
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !wasUpdated,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _closePage();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Leave Details'),
          leading: IconButton(
            onPressed: _closePage,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            if (widget.canManage) ...[
              IconButton(
                tooltip: 'Edit Leave',
                onPressed: _editLeave,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Delete Leave',
                onPressed: _deleteLeave,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const CircleAvatar(
                      radius: 38,
                      child: Icon(Icons.beach_access, size: 36),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      leave['representative'] ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(leave['status'] ?? ''),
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
                      label: 'Start date',
                      value: leave['startDate'] ?? '',
                    ),
                    const Divider(),
                    _AdminInfoRow(
                      label: 'End date',
                      value: leave['endDate'] ?? '',
                    ),
                    const Divider(),
                    _AdminInfoRow(
                      label: 'Status',
                      value: leave['status'] ?? '',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Reason',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  leave['reason'] ?? '',
                  style: const TextStyle(fontSize: 16, height: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegacyAddEditAdminLeavePage extends StatefulWidget {
  final Map<String, String>? existingLeave;

  const _LegacyAddEditAdminLeavePage({this.existingLeave});

  @override
  State<_LegacyAddEditAdminLeavePage> createState() =>
      _LegacyAddEditAdminLeavePageState();
}

class _LegacyAddEditAdminLeavePageState
    extends State<_LegacyAddEditAdminLeavePage> {
  final formKey = GlobalKey<FormState>();

  late final TextEditingController representativeController;
  late final TextEditingController startDateController;
  late final TextEditingController endDateController;
  late final TextEditingController reasonController;
  late String status;

  bool get isEditing => widget.existingLeave != null;

  @override
  void initState() {
    super.initState();
    final leave = widget.existingLeave;

    representativeController = TextEditingController(
      text: leave?['representative'] ?? '',
    );
    startDateController = TextEditingController(
      text: leave?['startDate'] ?? '',
    );
    endDateController = TextEditingController(text: leave?['endDate'] ?? '');
    reasonController = TextEditingController(text: leave?['reason'] ?? '');
    status = leave?['status'] ?? 'Upcoming';
  }

  @override
  void dispose() {
    representativeController.dispose();
    startDateController.dispose();
    endDateController.dispose();
    reasonController.dispose();
    super.dispose();
  }

  void _saveLeave() {
    if (!formKey.currentState!.validate()) return;

    Navigator.pop<Map<String, String>>(context, {
      'representative': representativeController.text.trim(),
      'startDate': startDateController.text.trim(),
      'endDate': endDateController.text.trim(),
      'reason': reasonController.text.trim(),
      'status': status,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(isEditing ? 'Edit Leave' : 'Add Leave')),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: representativeController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Representative',
                prefixIcon: Icon(Icons.badge_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Representative is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: startDateController,
              decoration: const InputDecoration(
                labelText: 'Start date',
                hintText: '2026-08-01',
                prefixIcon: Icon(Icons.calendar_today_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Start date is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: endDateController,
              decoration: const InputDecoration(
                labelText: 'End date',
                hintText: '2026-08-03',
                prefixIcon: Icon(Icons.event_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'End date is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: status,
              decoration: const InputDecoration(
                labelText: 'Status',
                prefixIcon: Icon(Icons.info_outline),
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'Current', child: Text('Current')),
                DropdownMenuItem(value: 'Upcoming', child: Text('Upcoming')),
                DropdownMenuItem(value: 'Previous', child: Text('Previous')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  status = value;
                });
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: reasonController,
              minLines: 4,
              maxLines: null,
              decoration: const InputDecoration(
                labelText: 'Leave reason / notes',
                alignLabelWithHint: true,
                prefixIcon: Icon(Icons.notes_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Leave reason is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _saveLeave,
              icon: const Icon(Icons.save_outlined),
              label: Text(isEditing ? 'Save Changes' : 'Save Leave'),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminRepresentativeReportsPage extends StatelessWidget {
  final String representativeName;

  const AdminRepresentativeReportsPage({
    super.key,
    required this.representativeName,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('$representativeName Reports')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AdminReportCard(
            representative: representativeName,
            type: 'Doctor',
            name: 'Dr. Samer Khalil',
            area: 'Mezzeh',
            date: '2026-07-24',
            report:
                'Discussed the new product and the doctor requested more samples.',
          ),
          AdminReportCard(
            representative: representativeName,
            type: 'Pharmacy',
            name: 'Al Shifa Pharmacy',
            area: 'Malki',
            date: '2026-07-23',
            report:
                'The pharmacist requested promotional material and product samples.',
          ),
        ],
      ),
    );
  }
}

class AdminRepresentativeEntitiesPage extends StatelessWidget {
  final String representativeName;
  final String entityType;

  const AdminRepresentativeEntitiesPage({
    super.key,
    required this.representativeName,
    required this.entityType,
  });

  @override
  Widget build(BuildContext context) {
    final isDoctors = entityType == 'Doctors';

    final items = isDoctors
        ? [
            {'name': 'Dr. Samer Khalil', 'area': 'Mezzeh', 'rating': 'A+'},
            {'name': 'Dr. Lina Ahmad', 'area': 'Malki', 'rating': 'A'},
          ]
        : [
            {'name': 'Al Shifa Pharmacy', 'area': 'Mezzeh', 'rating': 'A'},
            {'name': 'Al Amal Pharmacy', 'area': 'Kafr Sousa', 'rating': 'B'},
          ];

    return Scaffold(
      appBar: AppBar(title: Text('$representativeName $entityType')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];

          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ListTile(
              leading: CircleAvatar(
                child: Icon(
                  isDoctors
                      ? Icons.medical_services_outlined
                      : Icons.local_pharmacy_outlined,
                ),
              ),
              title: Text(
                item['name']!,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(item['area']!),
              trailing: Text(
                item['rating']!,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class AdminRepresentativeGiftsPage extends StatefulWidget {
  final String representativeName;

  const AdminRepresentativeGiftsPage({
    super.key,
    required this.representativeName,
  });

  @override
  State<AdminRepresentativeGiftsPage> createState() =>
      _AdminRepresentativeGiftsPageState();
}

class _AdminRepresentativeGiftsPageState
    extends State<AdminRepresentativeGiftsPage> {
  String selectedType = 'All';

  final List<Map<String, String>> gifts = [
    {
      'type': 'Doctor',
      'name': 'Dr. Samer Khalil',
      'gift': 'Product Samples',
      'date': '2026-07-24',
      'frequency': 'Monthly',
      'nextDate': '2026-08-24',
    },
    {
      'type': 'Pharmacy',
      'name': 'Al Shifa Pharmacy',
      'gift': 'Promotional Materials',
      'date': '2026-07-22',
      'frequency': 'One time',
      'nextDate': '-',
    },
    {
      'type': 'Doctor',
      'name': 'Dr. Lina Ahmad',
      'gift': 'Medical Notebook',
      'date': '2026-07-15',
      'frequency': 'Every 3 months',
      'nextDate': '2026-10-15',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final filteredGifts = gifts.where((gift) {
      return selectedType == 'All' || gift['type'] == selectedType;
    }).toList();

    return Scaffold(
      appBar: AppBar(title: Text('${widget.representativeName} Gifts')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All')),
              ButtonSegment(
                value: 'Doctor',
                label: Text('Doctors'),
                icon: Icon(Icons.medical_services_outlined),
              ),
              ButtonSegment(
                value: 'Pharmacy',
                label: Text('Pharmacies'),
                icon: Icon(Icons.local_pharmacy_outlined),
              ),
            ],
            selected: {selectedType},
            onSelectionChanged: (selection) {
              setState(() {
                selectedType = selection.first;
              });
            },
          ),

          const SizedBox(height: 20),

          Text(
            '${filteredGifts.length} Gifts',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 12),

          if (filteredGifts.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No gifts found')),
              ),
            ),

          ...filteredGifts.map(
            (gift) => AdminGiftCard(
              type: gift['type']!,
              recipientName: gift['name']!,
              giftName: gift['gift']!,
              date: gift['date']!,
              frequency: gift['frequency']!,
              nextDate: gift['nextDate']!,
            ),
          ),
        ],
      ),
    );
  }
}

class AdminGiftCard extends StatelessWidget {
  final String type;
  final String recipientName;
  final String giftName;
  final String date;
  final String frequency;
  final String nextDate;

  const AdminGiftCard({
    super.key,
    required this.type,
    required this.recipientName,
    required this.giftName,
    required this.date,
    required this.frequency,
    required this.nextDate,
  });

  @override
  Widget build(BuildContext context) {
    final isDoctor = type == 'Doctor';
    final hasReminder = nextDate != '-';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              child: Icon(
                isDoctor
                    ? Icons.medical_services_outlined
                    : Icons.local_pharmacy_outlined,
              ),
            ),

            const SizedBox(width: 12),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    recipientName,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 4),

                  Text(type),

                  const SizedBox(height: 10),

                  _AdminInfoRow(label: 'Gift', value: giftName),

                  _AdminInfoRow(label: 'Delivered on', value: date),

                  _AdminInfoRow(label: 'Frequency', value: frequency),

                  if (hasReminder)
                    _AdminInfoRow(label: 'Next reminder', value: nextDate),
                ],
              ),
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
      final loadedGifts = _decodeApiList(jsonDecode(responses[0].body));
      final loadedRepresentatives = _decodeApiList(
        jsonDecode(responses[1].body),
      );
      for (final gift in loadedGifts) {
        final type = gift['customer_type']?.toString();
        final giftStatus = gift['status']?.toString();
        if (_asInt(gift['id']) == null ||
            gift['delivered'] is! bool ||
            gift['is_periodic'] is! bool ||
            (type != null && type != 'doctor' && type != 'pharmacy') ||
            !const ['upcoming', 'overdue', 'completed'].contains(giftStatus)) {
          throw const FormatException('Malformed gift response.');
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
        error = exception is FormatException
            ? 'The server returned invalid gift data.'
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
    final query = search.trim().toLowerCase();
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
      final data = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      final type = data['customer_type']?.toString();
      final status = data['status']?.toString();
      if (_asInt(data['id']) != widget.giftId ||
          data['delivered'] is! bool ||
          data['is_periodic'] is! bool ||
          (type != null && type != 'doctor' && type != 'pharmacy') ||
          !const ['upcoming', 'overdue', 'completed'].contains(status)) {
        throw const FormatException();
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
        error = exception is FormatException
            ? 'The server returned invalid gift data.'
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
          content: Text(
            _exceptionMessage(exception, 'Could not delete gift.'),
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
        representatives = _decodeApiList(jsonDecode(responses[0].body));
        doctors = _decodeApiList(jsonDecode(responses[1].body));
        pharmacies = _decodeApiList(jsonDecode(responses[2].body));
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

class _LegacyAdminAllGiftsPage extends StatefulWidget {
  final List<String> visibleRepresentativeNames;
  final bool canManage;
  const _LegacyAdminAllGiftsPage({
    required this.visibleRepresentativeNames,
    required this.canManage,
  });

  @override
  State<_LegacyAdminAllGiftsPage> createState() =>
      _LegacyAdminAllGiftsPageState();
}

class _LegacyAdminAllGiftsPageState extends State<_LegacyAdminAllGiftsPage> {
  String selectedFilter = 'All';
  String searchText = '';

  final List<Map<String, String>> gifts = [
    {
      'representative': 'Ahmad Ali',
      'type': 'Doctor',
      'recipient': 'Dr. Samer Khalil',
      'gift': 'Product Samples',
      'date': '2026-07-24',
      'frequency': 'Monthly',
      'nextDate': '2026-08-24',
      'status': 'Upcoming',
    },
    {
      'representative': 'Omar Hassan',
      'type': 'Pharmacy',
      'recipient': 'Al Shifa Pharmacy',
      'gift': 'Promotional Materials',
      'date': '2026-07-22',
      'frequency': 'One time',
      'nextDate': '-',
      'status': 'Completed',
    },
    {
      'representative': 'Khaled Mahmoud',
      'type': 'Doctor',
      'recipient': 'Dr. Lina Ahmad',
      'gift': 'Medical Notebook',
      'date': '2026-04-15',
      'frequency': 'Every 3 months',
      'nextDate': '2026-07-15',
      'status': 'Overdue',
    },
  ];

  Future<void> _addGift() async {
    final newGift = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(builder: (_) => const AddAdminGiftPage()),
    );

    if (newGift == null || !mounted) return;

    setState(() {
      gifts.add(newGift);
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${newGift['gift']} added successfully')),
    );
  }

  Future<void> _openGiftDetails(Map<String, String> gift) async {
    final result = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => AdminGiftDetailsPage(
          gift: Map<String, String>.from(gift),
          canManage: widget.canManage,
        ),
      ),
    );

    if (result == null || !mounted) return;

    final originalIndex = gifts.indexOf(gift);
    if (originalIndex == -1) return;

    final wasDeleted = result['_deleted'] == 'true';

    setState(() {
      if (wasDeleted) {
        gifts.removeAt(originalIndex);
      } else {
        gifts[originalIndex] = result;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          wasDeleted
              ? '${gift['gift']} deleted successfully'
              : '${result['gift']} updated successfully',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = searchText.trim().toLowerCase();

    final filteredGifts = gifts.where((gift) {
      final matchesFilter =
          selectedFilter == 'All' || gift['status'] == selectedFilter;

      final matchesSearch =
          gift['representative']!.toLowerCase().contains(query) ||
          gift['recipient']!.toLowerCase().contains(query) ||
          gift['gift']!.toLowerCase().contains(query);

      return widget.visibleRepresentativeNames.contains(
            gift['representative'],
          ) &&
          matchesFilter &&
          matchesSearch;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('All Gifts & Reminders'),
        actions: [
          if (widget.canManage)
            IconButton(
              tooltip: 'Add Gift',
              onPressed: _addGift,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search',
              hintText: 'Representative, recipient or gift',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              setState(() {
                searchText = value;
              });
            },
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All')),
              ButtonSegment(value: 'Upcoming', label: Text('Upcoming')),
              ButtonSegment(value: 'Overdue', label: Text('Overdue')),
              ButtonSegment(value: 'Completed', label: Text('Completed')),
            ],
            selected: {selectedFilter},
            onSelectionChanged: (selection) {
              setState(() {
                selectedFilter = selection.first;
              });
            },
          ),
          const SizedBox(height: 20),
          Text(
            '${filteredGifts.length} Gift Records',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          if (filteredGifts.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No gift records found')),
              ),
            ),
          ...filteredGifts.map(
            (gift) => AdminAllGiftCard(
              representative: gift['representative']!,
              type: gift['type']!,
              recipient: gift['recipient']!,
              giftName: gift['gift']!,
              date: gift['date']!,
              frequency: gift['frequency']!,
              nextDate: gift['nextDate']!,
              status: gift['status']!,
              onTap: () => _openGiftDetails(gift),
            ),
          ),
        ],
      ),
    );
  }
}

class AdminAllGiftCard extends StatelessWidget {
  final String representative;
  final String type;
  final String recipient;
  final String giftName;
  final String date;
  final String frequency;
  final String nextDate;
  final String status;
  final VoidCallback onTap;

  const AdminAllGiftCard({
    super.key,
    required this.representative,
    required this.type,
    required this.recipient,
    required this.giftName,
    required this.date,
    required this.frequency,
    required this.nextDate,
    required this.status,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    IconData statusIcon;

    if (status == 'Overdue') {
      statusIcon = Icons.warning_amber_outlined;
    } else if (status == 'Upcoming') {
      statusIcon = Icons.notifications_active_outlined;
    } else {
      statusIcon = Icons.check_circle_outline;
    }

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
              CircleAvatar(child: Icon(statusIcon)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recipient,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('$type • $status'),
                    const SizedBox(height: 8),
                    _AdminInfoRow(
                      label: 'Representative',
                      value: representative,
                    ),
                    _AdminInfoRow(label: 'Gift', value: giftName),
                    _AdminInfoRow(label: 'Delivered on', value: date),
                    _AdminInfoRow(label: 'Frequency', value: frequency),
                    if (nextDate != '-')
                      _AdminInfoRow(label: 'Next reminder', value: nextDate),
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

class AddAdminGiftPage extends StatefulWidget {
  const AddAdminGiftPage({super.key});

  @override
  State<AddAdminGiftPage> createState() => _AddAdminGiftPageState();
}

class _AddAdminGiftPageState extends State<AddAdminGiftPage> {
  final formKey = GlobalKey<FormState>();
  final recipientController = TextEditingController();
  final giftController = TextEditingController();
  final dateController = TextEditingController(text: '2026-07-27');
  final nextDateController = TextEditingController();

  String representative = 'Ahmad Ali';
  String type = 'Doctor';
  String frequency = 'One time';
  String status = 'Completed';

  final representatives = const ['Ahmad Ali', 'Omar Hassan', 'Khaled Mahmoud'];

  @override
  void dispose() {
    recipientController.dispose();
    giftController.dispose();
    dateController.dispose();
    nextDateController.dispose();
    super.dispose();
  }

  void _saveGift() {
    if (!formKey.currentState!.validate()) return;

    Navigator.pop<Map<String, String>>(context, {
      'representative': representative,
      'type': type,
      'recipient': recipientController.text.trim(),
      'gift': giftController.text.trim(),
      'date': dateController.text.trim(),
      'frequency': frequency,
      'nextDate': frequency == 'One time'
          ? '-'
          : nextDateController.text.trim(),
      'status': status,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add Gift')),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: representative,
              decoration: const InputDecoration(
                labelText: 'Representative',
                border: OutlineInputBorder(),
              ),
              items: representatives
                  .map(
                    (item) => DropdownMenuItem(value: item, child: Text(item)),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => representative = value);
              },
            ),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Doctor', label: Text('Doctor')),
                ButtonSegment(value: 'Pharmacy', label: Text('Pharmacy')),
              ],
              selected: {type},
              onSelectionChanged: (selection) {
                setState(() => type = selection.first);
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: recipientController,
              decoration: InputDecoration(
                labelText: type == 'Doctor' ? 'Doctor name' : 'Pharmacy name',
                border: const OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Recipient name is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: giftController,
              decoration: const InputDecoration(
                labelText: 'Gift',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Gift is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: dateController,
              decoration: const InputDecoration(
                labelText: 'Delivery date',
                hintText: 'YYYY-MM-DD',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Delivery date is required'
                  : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: frequency,
              decoration: const InputDecoration(
                labelText: 'Frequency',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'One time', child: Text('One time')),
                DropdownMenuItem(value: 'Weekly', child: Text('Weekly')),
                DropdownMenuItem(value: 'Monthly', child: Text('Monthly')),
                DropdownMenuItem(
                  value: 'Every 3 months',
                  child: Text('Every 3 months'),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  frequency = value;
                  if (frequency == 'One time') nextDateController.clear();
                });
              },
            ),
            if (frequency != 'One time') ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: nextDateController,
                decoration: const InputDecoration(
                  labelText: 'Next reminder date',
                  hintText: 'YYYY-MM-DD',
                  border: OutlineInputBorder(),
                ),
                validator: (value) =>
                    frequency != 'One time' &&
                        (value == null || value.trim().isEmpty)
                    ? 'Next reminder date is required'
                    : null,
              ),
            ],
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: status,
              decoration: const InputDecoration(
                labelText: 'Status',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'Upcoming', child: Text('Upcoming')),
                DropdownMenuItem(value: 'Overdue', child: Text('Overdue')),
                DropdownMenuItem(value: 'Completed', child: Text('Completed')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => status = value);
              },
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _saveGift,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save Gift'),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminGiftDetailsPage extends StatefulWidget {
  final Map<String, String> gift;
  final bool canManage;

  const AdminGiftDetailsPage({
    super.key,
    required this.gift,
    required this.canManage,
  });

  @override
  State<AdminGiftDetailsPage> createState() => _AdminGiftDetailsPageState();
}

class _AdminGiftDetailsPageState extends State<AdminGiftDetailsPage> {
  late Map<String, String> gift;
  bool wasUpdated = false;

  @override
  void initState() {
    super.initState();
    gift = Map<String, String>.from(widget.gift);
  }

  void _closePage() {
    if (wasUpdated) {
      Navigator.pop<Map<String, String>>(context, gift);
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _editGift() async {
    final updatedGift = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => EditAdminGiftPage(gift: Map<String, String>.from(gift)),
      ),
    );

    if (updatedGift == null || !mounted) return;

    setState(() {
      gift = updatedGift;
      wasUpdated = true;
    });
  }

  Future<void> _deleteGift() async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Gift?'),
        content: Text(
          'Delete "${gift['gift']}" for ${gift['recipient']}? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete'),
          ),
        ],
      ),
    );

    if (shouldDelete != true || !mounted) return;

    Navigator.pop<Map<String, String>>(context, {'_deleted': 'true', ...gift});
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !wasUpdated,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _closePage();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Gift Details'),
          leading: IconButton(
            onPressed: _closePage,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            if (widget.canManage) ...[
              IconButton(
                tooltip: 'Edit Gift',
                onPressed: _editGift,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Delete Gift',
                onPressed: _deleteGift,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        body: ListView(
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
                      gift['gift'] ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(gift['recipient'] ?? ''),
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
                      label: 'Representative',
                      value: gift['representative'] ?? '',
                    ),
                    const Divider(),
                    _AdminInfoRow(label: 'Type', value: gift['type'] ?? ''),
                    const Divider(),
                    _AdminInfoRow(
                      label: 'Recipient',
                      value: gift['recipient'] ?? '',
                    ),
                    const Divider(),
                    _AdminInfoRow(
                      label: 'Delivered on',
                      value: gift['date'] ?? '',
                    ),
                    const Divider(),
                    _AdminInfoRow(
                      label: 'Frequency',
                      value: gift['frequency'] ?? '',
                    ),
                    if ((gift['nextDate'] ?? '-') != '-') ...[
                      const Divider(),
                      _AdminInfoRow(
                        label: 'Next reminder',
                        value: gift['nextDate'] ?? '',
                      ),
                    ],
                    const Divider(),
                    _AdminInfoRow(label: 'Status', value: gift['status'] ?? ''),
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

class EditAdminGiftPage extends StatefulWidget {
  final Map<String, String> gift;

  const EditAdminGiftPage({super.key, required this.gift});

  @override
  State<EditAdminGiftPage> createState() => _EditAdminGiftPageState();
}

class _EditAdminGiftPageState extends State<EditAdminGiftPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController recipientController;
  late final TextEditingController giftController;
  late final TextEditingController dateController;
  late final TextEditingController nextDateController;

  late String representative;
  late String type;
  late String frequency;
  late String status;

  final representatives = const ['Ahmad Ali', 'Omar Hassan', 'Khaled Mahmoud'];

  @override
  void initState() {
    super.initState();
    recipientController = TextEditingController(text: widget.gift['recipient']);
    giftController = TextEditingController(text: widget.gift['gift']);
    dateController = TextEditingController(text: widget.gift['date']);
    nextDateController = TextEditingController(
      text: widget.gift['nextDate'] == '-' ? '' : widget.gift['nextDate'],
    );
    representative = widget.gift['representative'] ?? representatives.first;
    type = widget.gift['type'] ?? 'Doctor';
    frequency = widget.gift['frequency'] ?? 'One time';
    status = widget.gift['status'] ?? 'Completed';
  }

  @override
  void dispose() {
    recipientController.dispose();
    giftController.dispose();
    dateController.dispose();
    nextDateController.dispose();
    super.dispose();
  }

  void _saveChanges() {
    if (!formKey.currentState!.validate()) return;

    Navigator.pop<Map<String, String>>(context, {
      'representative': representative,
      'type': type,
      'recipient': recipientController.text.trim(),
      'gift': giftController.text.trim(),
      'date': dateController.text.trim(),
      'frequency': frequency,
      'nextDate': frequency == 'One time'
          ? '-'
          : nextDateController.text.trim(),
      'status': status,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Edit Gift')),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: representative,
              decoration: const InputDecoration(
                labelText: 'Representative',
                border: OutlineInputBorder(),
              ),
              items: representatives
                  .map(
                    (item) => DropdownMenuItem(value: item, child: Text(item)),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => representative = value);
              },
            ),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Doctor', label: Text('Doctor')),
                ButtonSegment(value: 'Pharmacy', label: Text('Pharmacy')),
              ],
              selected: {type},
              onSelectionChanged: (selection) {
                setState(() => type = selection.first);
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: recipientController,
              decoration: InputDecoration(
                labelText: type == 'Doctor' ? 'Doctor name' : 'Pharmacy name',
                border: const OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Recipient name is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: giftController,
              decoration: const InputDecoration(
                labelText: 'Gift',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Gift is required'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: dateController,
              decoration: const InputDecoration(
                labelText: 'Delivery date',
                hintText: 'YYYY-MM-DD',
                border: OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Delivery date is required'
                  : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: frequency,
              decoration: const InputDecoration(
                labelText: 'Frequency',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'One time', child: Text('One time')),
                DropdownMenuItem(value: 'Weekly', child: Text('Weekly')),
                DropdownMenuItem(value: 'Monthly', child: Text('Monthly')),
                DropdownMenuItem(
                  value: 'Every 3 months',
                  child: Text('Every 3 months'),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  frequency = value;
                  if (frequency == 'One time') nextDateController.clear();
                });
              },
            ),
            if (frequency != 'One time') ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: nextDateController,
                decoration: const InputDecoration(
                  labelText: 'Next reminder date',
                  hintText: 'YYYY-MM-DD',
                  border: OutlineInputBorder(),
                ),
                validator: (value) =>
                    frequency != 'One time' &&
                        (value == null || value.trim().isEmpty)
                    ? 'Next reminder date is required'
                    : null,
              ),
            ],
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: status,
              decoration: const InputDecoration(
                labelText: 'Status',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'Upcoming', child: Text('Upcoming')),
                DropdownMenuItem(value: 'Overdue', child: Text('Overdue')),
                DropdownMenuItem(value: 'Completed', child: Text('Completed')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => status = value);
              },
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _saveChanges,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save Changes'),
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
  List<Map<String, dynamic>> entities = [], representatives = [];
  bool loading = true;
  String? error;
  String type = 'All', support = 'All', search = '';
  int? representativeId;
  bool get canCreate => widget.role == 'general_manager';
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
        apiClient.get('/doctors/'),
        apiClient.get('/pharmacies/'),
        apiClient.get('/representatives/'),
      ]);
      if (responses.any((r) => r.statusCode != 200)) throw Exception();
      final doctors = _decodeApiList(
        jsonDecode(responses[0].body),
      ).map((e) => {...e, '_entity_type': 'Doctor'});
      final pharmacies = _decodeApiList(
        jsonDecode(responses[1].body),
      ).map((e) => {...e, '_entity_type': 'Pharmacy'});
      final reps = _decodeApiList(jsonDecode(responses[2].body));
      for (final entity in [...doctors, ...pharmacies]) {
        if (_asInt(entity['id']) == null ||
            (entity['name']?.toString().trim().isEmpty ?? true)) {
          throw const FormatException();
        }
      }
      if (!mounted) return;
      setState(() {
        entities = [...doctors, ...pharmacies];
        representatives = reps;
        if (representativeId != null &&
            !reps.any((r) => _asInt(r['id']) == representativeId)) {
          representativeId = null;
        }
        loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Could not load doctors and pharmacies.';
        });
      }
    }
  }

  List<Map<String, dynamic>> get filtered {
    final q = search.trim().toLowerCase();
    return entities.where((e) {
      final matchesType = type == 'All' || e['_entity_type'] == type;
      final matchesSupport =
          support == 'All' ||
          (support == 'Supportive') == (e['is_supportive'] == true);
      final matchesRep =
          representativeId == null ||
          _asInt(e['representative']) == representativeId;
      final haystack = [
        e['name'],
        e['area_name'],
        e['representative_name'],
        e['specialty'],
        e['pharmacist_name'],
        e['phone'],
        e['address'],
      ].map((v) => v?.toString().toLowerCase() ?? '').join(' ');
      return matchesType &&
          matchesSupport &&
          matchesRep &&
          haystack.contains(q);
    }).toList();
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

  @override
  Widget build(BuildContext context) {
    final items = filtered;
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
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search',
                      hintText: 'Name, area, representative, phone or address',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => search = v),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'All', label: Text('All')),
                      ButtonSegment(value: 'Doctor', label: Text('Doctors')),
                      ButtonSegment(
                        value: 'Pharmacy',
                        label: Text('Pharmacies'),
                      ),
                    ],
                    selected: {type},
                    onSelectionChanged: (v) => setState(() => type = v.first),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'All', label: Text('All Status')),
                      ButtonSegment(
                        value: 'Supportive',
                        label: Text('Supportive'),
                      ),
                      ButtonSegment(
                        value: 'Not Supportive',
                        label: Text('Not Supportive'),
                      ),
                    ],
                    selected: {support},
                    onSelectionChanged: (v) =>
                        setState(() => support = v.first),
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
                      ...representatives.map(
                        (r) => DropdownMenuItem<int?>(
                          value: _asInt(r['id']),
                          child: Text(_representativeDisplayName(r)),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() => representativeId = v),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '${items.length} Results',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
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
            'Rating: ${_entityValue(entity['rating'])}',
            entity['is_supportive'] == true ? 'Supportive' : 'Not supportive',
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
  bool loading = true, deleting = false, changed = false;
  String? error;
  bool get doctor => widget.entityType == 'Doctor';
  String get base => doctor ? 'doctors' : 'pharmacies';
  bool get canDelete => widget.role == 'general_manager';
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
      final decoded = jsonDecode(response.body);
      if (decoded is! Map ||
          _asInt(decoded['id']) == null ||
          (decoded['name']?.toString().trim().isEmpty ?? true)) {
        throw const FormatException();
      }
      if (mounted) {
        setState(() {
          entity = Map<String, dynamic>.from(decoded);
          loading = false;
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
          if (entity != null)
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
    final rows = <MapEntry<String, String>>[
      MapEntry('Name', _entityValue(e['name'])),
      if (doctor)
        MapEntry('Specialty', _entityValue(e['specialty']))
      else
        MapEntry('Pharmacist Name', _entityValue(e['pharmacist_name'])),
      MapEntry('Phone', _entityValue(e['phone'])),
      MapEntry('Rating', _entityValue(e['rating'])),
      MapEntry('Area', _entityValue(e['area_name'])),
      MapEntry('Address', _entityValue(e['address'])),
      MapEntry(
        'Representative',
        e['representative'] == null
            ? 'Unassigned'
            : _entityValue(e['representative_name']),
      ),
      if (doctor)
        MapEntry('Nearest Pharmacy', _entityValue(e['nearest_pharmacy_name'])),
      MapEntry('Supportive', e['is_supportive'] == true ? 'Yes' : 'No'),
      MapEntry(
        'Social Media Interest',
        e['interested_in_social_media'] == true
            ? 'Interested'
            : 'Not interested',
      ),
      if (e['is_supportive'] != true)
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
      ],
    );
  }
}

class AddAdminEntityPage extends StatelessWidget {
  const AddAdminEntityPage({super.key});
  @override
  Widget build(BuildContext context) => const _AdminEntityFormPage();
}

class EditAdminEntityPage extends StatelessWidget {
  final String entityType;
  final Map<String, dynamic> entity;
  const EditAdminEntityPage({
    super.key,
    required this.entityType,
    required this.entity,
  });
  @override
  Widget build(BuildContext context) =>
      _AdminEntityFormPage(entityType: entityType, entity: entity);
}

class _AdminEntityFormPage extends StatefulWidget {
  final String? entityType;
  final Map<String, dynamic>? entity;
  const _AdminEntityFormPage({this.entityType, this.entity});
  @override
  State<_AdminEntityFormPage> createState() => _AdminEntityFormPageState();
}

class _AdminEntityFormPageState extends State<_AdminEntityFormPage> {
  final key = GlobalKey<FormState>();
  late final TextEditingController name, secondary, phone, address, reason;
  String type = 'Doctor', rating = 'A';
  int? areaId, representativeId, nearestPharmacyId;
  bool supportive = true, social = false, loading = true, saving = false;
  String? loadError, saveError;
  List<Map<String, dynamic>> representatives = [], areas = [], pharmacies = [];
  bool get editing => widget.entity != null;
  bool get doctor => type == 'Doctor';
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
    reason = TextEditingController(
      text: e?['not_supportive_reason']?.toString(),
    );
    rating = e?['rating']?.toString() ?? 'A';
    areaId = _asInt(e?['area']);
    representativeId = _asInt(e?['representative']);
    nearestPharmacyId = _asInt(e?['nearest_pharmacy']);
    supportive = e?['is_supportive'] != false;
    social = e?['interested_in_social_media'] == true;
    _loadOptions();
  }

  @override
  void dispose() {
    name.dispose();
    secondary.dispose();
    phone.dispose();
    address.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() {
      loading = true;
      loadError = null;
    });
    try {
      final calls = [
        apiClient.get('/representatives/'),
        apiClient.get('/areas/'),
        if (doctor) apiClient.get('/pharmacies/'),
      ];
      final responses = await Future.wait(calls);
      if (responses.any((r) => r.statusCode != 200)) throw Exception();
      if (!mounted) return;
      setState(() {
        representatives = _decodeApiList(jsonDecode(responses[0].body));
        areas = _decodeApiList(jsonDecode(responses[1].body));
        pharmacies = doctor
            ? _decodeApiList(jsonDecode(responses[2].body))
            : [];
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
    setState(() {
      saving = true;
      saveError = null;
    });
    final body = <String, dynamic>{
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'rating': rating,
      'area': areaId,
      'address': address.text.trim(),
      'representative': representativeId,
      'is_supportive': supportive,
      'interested_in_social_media': social,
      'not_supportive_reason': supportive ? null : reason.text.trim(),
    };
    if (doctor) {
      body['specialty'] = secondary.text.trim();
      body['nearest_pharmacy'] = nearestPharmacyId;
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
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          saveError = _exceptionMessage(
            e,
            'Could not save ${doctor ? 'doctor' : 'pharmacy'}.',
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
  }) => TextFormField(
    controller: c,
    maxLines: lines,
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
                field(phone, 'Phone'),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: rating,
                  decoration: const InputDecoration(
                    labelText: 'Rating',
                    border: OutlineInputBorder(),
                  ),
                  items: const ['A+', 'A', 'B', 'C']
                      .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => rating = v);
                  },
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  initialValue: areas.any((a) => _asInt(a['id']) == areaId)
                      ? areaId
                      : null,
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
                ),
                const SizedBox(height: 16),
                field(address, 'Address'),
                const SizedBox(height: 16),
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
                if (doctor) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int?>(
                    initialValue:
                        pharmacies.any(
                          (p) => _asInt(p['id']) == nearestPharmacyId,
                        )
                        ? nearestPharmacyId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Nearest Pharmacy (optional)',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('None'),
                      ),
                      ...pharmacies.map(
                        (p) => DropdownMenuItem<int?>(
                          value: _asInt(p['id']),
                          child: Text(p['name']?.toString() ?? ''),
                        ),
                      ),
                    ],
                    onChanged: (v) => nearestPharmacyId = v,
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Supportive'),
                  value: supportive,
                  onChanged: saving
                      ? null
                      : (v) => setState(() {
                          supportive = v;
                          if (v) reason.clear();
                        }),
                ),
                if (!supportive) ...[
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
                if (saveError != null)
                  Text(
                    saveError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 20),
                FilledButton.icon(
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

class _LegacyAdminEntitiesPage extends StatefulWidget {
  final List<String> visibleRepresentativeNames;
  final bool canManage;
  const _LegacyAdminEntitiesPage({
    required this.visibleRepresentativeNames,
    required this.canManage,
  });

  @override
  State<_LegacyAdminEntitiesPage> createState() =>
      _LegacyAdminEntitiesPageState();
}

class _LegacyAdminEntitiesPageState extends State<_LegacyAdminEntitiesPage> {
  String selectedType = 'All';
  String selectedSupportStatus = 'All';
  String selectedRepresentative = 'All Representatives';
  String searchText = '';

  List<String> get representatives => [
    'All Representatives',
    ...widget.visibleRepresentativeNames,
  ];

  final List<Map<String, String>> entities = [
    {
      'type': 'Doctor',
      'name': 'Dr. Samer Khalil',
      'area': 'Mezzeh',
      'rating': 'A+',
      'supportive': 'Yes',
      'notSupportiveReason': '',
      'representative': 'Ahmad Ali',
      'specialty': 'Cardiology',
      'phone': '0930000001',
    },
    {
      'type': 'Doctor',
      'name': 'Dr. Lina Ahmad',
      'area': 'Abu Rummaneh',
      'rating': 'A',
      'supportive': 'No',
      'notSupportiveReason': 'Currently supports a competing product.',
      'representative': 'Khaled Mahmoud',
      'specialty': 'Dermatology',
      'phone': '0930000002',
    },
    {
      'type': 'Pharmacy',
      'name': 'Al Shifa Pharmacy',
      'area': 'Malki',
      'rating': 'A',
      'supportive': 'Yes',
      'notSupportiveReason': '',
      'representative': 'Omar Hassan',
      'specialty': 'Responsible pharmacist: Dr. Rami',
      'phone': '0930000003',
    },
    {
      'type': 'Pharmacy',
      'name': 'Al Amal Pharmacy',
      'area': 'Kafr Sousa',
      'rating': 'B',
      'supportive': 'No',
      'notSupportiveReason': 'Not interested in the product at this time.',
      'representative': 'Ahmad Ali',
      'specialty': 'Responsible pharmacist: Dr. Nour',
      'phone': '0930000004',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final query = searchText.trim().toLowerCase();

    final filteredEntities = entities.where((entity) {
      final matchesType =
          selectedType == 'All' || entity['type'] == selectedType;

      final matchesRepresentative =
          selectedRepresentative == 'All Representatives' ||
          entity['representative'] == selectedRepresentative;

      final matchesSupportStatus =
          selectedSupportStatus == 'All' ||
          entity['supportive'] == selectedSupportStatus;

      final matchesSearch =
          entity['name']!.toLowerCase().contains(query) ||
          entity['area']!.toLowerCase().contains(query) ||
          entity['representative']!.toLowerCase().contains(query);

      return widget.visibleRepresentativeNames.contains(
            entity['representative'],
          ) &&
          matchesType &&
          matchesRepresentative &&
          matchesSupportStatus &&
          matchesSearch;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Doctors & Pharmacies'),
        actions: [
          if (widget.canManage)
            IconButton(
              tooltip: 'Add Doctor or Pharmacy',
              onPressed: () async {
                final newEntity = await Navigator.push<Map<String, String>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _LegacyAddAdminEntityPage(
                      representatives: representatives
                          .where(
                            (representative) =>
                                representative != 'All Representatives',
                          )
                          .toList(),
                    ),
                  ),
                );

                if (newEntity == null) return;

                setState(() {
                  entities.add(newEntity);
                });
              },
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search',
              hintText: 'Name, area or representative',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              setState(() {
                searchText = value;
              });
            },
          ),

          const SizedBox(height: 12),

          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All')),
              ButtonSegment(
                value: 'Doctor',
                label: Text('Doctors'),
                icon: Icon(Icons.medical_services_outlined),
              ),
              ButtonSegment(
                value: 'Pharmacy',
                label: Text('Pharmacies'),
                icon: Icon(Icons.local_pharmacy_outlined),
              ),
            ],
            selected: {selectedType},
            onSelectionChanged: (selection) {
              setState(() {
                selectedType = selection.first;
              });
            },
          ),

          const SizedBox(height: 12),

          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All Status')),
              ButtonSegment(
                value: 'Yes',
                label: Text('Supportive'),
                icon: Icon(Icons.thumb_up_outlined),
              ),
              ButtonSegment(
                value: 'No',
                label: Text('Not Supportive'),
                icon: Icon(Icons.thumb_down_outlined),
              ),
            ],
            selected: {selectedSupportStatus},
            onSelectionChanged: (selection) {
              setState(() {
                selectedSupportStatus = selection.first;
              });
            },
          ),

          const SizedBox(height: 12),

          const SizedBox(height: 12),

          DropdownButtonFormField<String>(
            initialValue: selectedRepresentative,
            decoration: const InputDecoration(
              labelText: 'Representative',
              border: OutlineInputBorder(),
            ),
            items: representatives.map((representative) {
              return DropdownMenuItem(
                value: representative,
                child: Text(representative),
              );
            }).toList(),
            onChanged: (value) {
              if (value == null) return;

              setState(() {
                selectedRepresentative = value;
              });
            },
          ),

          const SizedBox(height: 20),

          Text(
            '${filteredEntities.length} Results',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 12),

          if (filteredEntities.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No results found')),
              ),
            ),

          ...filteredEntities.map((entity) {
            return _LegacyAdminEntityCard(
              type: entity['type'] ?? '',
              name: entity['name'] ?? '',
              area: entity['area'] ?? '',
              rating: entity['rating'] ?? '',
              supportive: entity['supportive'] ?? 'No',
              representative: entity['representative'] ?? '',
              additionalInfo: entity['specialty'] ?? '',
              phone: entity['phone'] ?? '',
              onTap: () async {
                final updatedEntity = await Navigator.push<Map<String, String>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _LegacyAdminEntityDetailsPage(
                      type: entity['type'] ?? '',
                      name: entity['name'] ?? '',
                      area: entity['area'] ?? '',
                      rating: entity['rating'] ?? '',
                      supportive: entity['supportive'] ?? 'No',
                      representative: entity['representative'] ?? '',
                      additionalInfo: entity['specialty'] ?? '',
                      phone: entity['phone'] ?? '',
                      notSupportiveReason: entity['notSupportiveReason'] ?? '',
                      canManage: widget.canManage,
                    ),
                  ),
                );

                if (updatedEntity == null || !mounted) {
                  return;
                }

                final originalIndex = entities.indexOf(entity);

                if (originalIndex == -1) {
                  return;
                }

                final wasDeleted = updatedEntity['_deleted'] == 'true';

                setState(() {
                  if (wasDeleted) {
                    entities.removeAt(originalIndex);
                  } else {
                    entities[originalIndex] = updatedEntity;
                  }
                });

                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      wasDeleted
                          ? '${entity['name']} deleted successfully'
                          : '${updatedEntity['name']} updated successfully',
                    ),
                  ),
                );
              },
            );
          }),
        ],
      ),
    );
  }
}

class _LegacyAdminEntityCard extends StatelessWidget {
  final String type;
  final String name;
  final String area;
  final String rating;
  final String supportive;
  final String representative;
  final String additionalInfo;
  final String phone;
  final VoidCallback onTap;

  const _LegacyAdminEntityCard({
    required this.type,
    required this.name,
    required this.area,
    required this.rating,
    required this.supportive,
    required this.representative,
    required this.additionalInfo,
    required this.phone,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDoctor = type == 'Doctor';
    final isSupportive = supportive == 'Yes';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.all(16),

        leading: CircleAvatar(
          child: Icon(
            isDoctor
                ? Icons.medical_services_outlined
                : Icons.local_pharmacy_outlined,
          ),
        ),

        title: Text(
          name,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),

        subtitle: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$type • $area'),
              const SizedBox(height: 4),
              Text(
                isDoctor
                    ? 'Specialty: $additionalInfo'
                    : 'Responsible pharmacist: $additionalInfo',
              ),
              const SizedBox(height: 4),
              Text('Representative: $representative'),
              const SizedBox(height: 8),

              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(
                    avatar: const Icon(Icons.star_outline, size: 18),
                    label: Text('Rating $rating'),
                  ),
                  Chip(
                    avatar: Icon(
                      isSupportive
                          ? Icons.thumb_up_outlined
                          : Icons.thumb_down_outlined,
                      size: 18,
                    ),
                    label: Text(isSupportive ? 'Supportive' : 'Not Supportive'),
                  ),
                ],
              ),
            ],
          ),
        ),

        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      ),
    );
  }
}

class _LegacyAdminEntityDetailsPage extends StatefulWidget {
  final String type;
  final String name;
  final String area;
  final String rating;
  final String supportive;
  final String representative;
  final String additionalInfo;
  final String phone;
  final String notSupportiveReason;
  final bool canManage;

  const _LegacyAdminEntityDetailsPage({
    required this.type,
    required this.name,
    required this.area,
    required this.rating,
    required this.supportive,
    required this.representative,
    required this.additionalInfo,
    required this.phone,
    required this.notSupportiveReason,
    required this.canManage,
  });

  @override
  State<_LegacyAdminEntityDetailsPage> createState() =>
      _LegacyAdminEntityDetailsPageState();
}

class _LegacyAdminEntityDetailsPageState
    extends State<_LegacyAdminEntityDetailsPage> {
  late String type;
  late String name;
  late String area;
  late String rating;
  late String supportive;
  late String representative;
  late String additionalInfo;
  late String phone;
  late String notSupportiveReason;

  bool wasUpdated = false;

  @override
  void initState() {
    super.initState();

    type = widget.type;
    name = widget.name;
    area = widget.area;
    rating = widget.rating;
    supportive = widget.supportive;
    representative = widget.representative;
    additionalInfo = widget.additionalInfo;
    phone = widget.phone;
    notSupportiveReason = widget.notSupportiveReason;
  }

  Map<String, String> get currentEntity {
    return {
      'type': type,
      'name': name,
      'area': area,
      'rating': rating,
      'supportive': supportive,
      'representative': representative,
      'specialty': additionalInfo,
      'phone': phone,
      'notSupportiveReason': notSupportiveReason,
    };
  }

  void _closePage() {
    if (wasUpdated) {
      Navigator.pop<Map<String, String>>(context, currentEntity);
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _deleteEntity() async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text('Delete $type?'),
          content: Text(
            'Are you sure you want to delete "$name"? This action cannot be undone.',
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

    Navigator.pop<Map<String, String>>(context, {
      '_deleted': 'true',
      'type': type,
      'name': name,
      'area': area,
      'rating': rating,
      'supportive': supportive,
      'representative': representative,
      'specialty': additionalInfo,
      'phone': phone,
      'notSupportiveReason': notSupportiveReason,
    });
  }

  Future<void> _editEntity() async {
    final updatedEntity = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => _LegacyEditAdminEntityPage(
          type: type,
          name: name,
          area: area,
          rating: rating,
          supportive: supportive,
          representative: representative,
          additionalInfo: additionalInfo,
          phone: phone,
          notSupportiveReason: notSupportiveReason,
        ),
      ),
    );

    if (updatedEntity == null || !mounted) {
      return;
    }

    setState(() {
      type = updatedEntity['type'] ?? type;
      name = updatedEntity['name'] ?? name;
      area = updatedEntity['area'] ?? area;
      rating = updatedEntity['rating'] ?? rating;
      supportive = updatedEntity['supportive'] ?? supportive;
      representative = updatedEntity['representative'] ?? representative;
      additionalInfo = updatedEntity['specialty'] ?? additionalInfo;
      phone = updatedEntity['phone'] ?? phone;
      notSupportiveReason =
          updatedEntity['notSupportiveReason'] ?? notSupportiveReason;
      wasUpdated = true;
    });

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Changes saved successfully')));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !wasUpdated,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }

        _closePage();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('$type Details'),
          leading: IconButton(
            tooltip: 'Back',
            onPressed: _closePage,
            icon: const Icon(Icons.arrow_back),
          ),
          actions: [
            if (widget.canManage) ...[
              IconButton(
                tooltip: 'Edit $type',
                onPressed: _editEntity,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Delete $type',
                onPressed: _deleteEntity,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 35,
                      child: Icon(
                        type == 'Doctor'
                            ? Icons.medical_services_outlined
                            : Icons.local_pharmacy_outlined,
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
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
                    _AdminInfoRow(label: 'Type', value: type),
                    const Divider(),
                    _AdminInfoRow(label: 'Area / Address', value: area),
                    const Divider(),
                    _AdminInfoRow(
                      label: type == 'Doctor'
                          ? 'Specialty'
                          : 'Responsible pharmacist',
                      value: additionalInfo,
                    ),
                    const Divider(),
                    _AdminInfoRow(label: 'Phone', value: phone),
                    const Divider(),
                    _AdminInfoRow(label: 'Rating', value: rating),
                    const Divider(),
                    _AdminInfoRow(label: 'Supportive', value: supportive),
                    if (supportive == 'No') ...[
                      const Divider(),
                      _AdminInfoRow(
                        label: 'Not supportive reason',
                        value: notSupportiveReason.isEmpty
                            ? 'No reason provided'
                            : notSupportiveReason,
                      ),
                    ],
                    const Divider(),
                    _AdminInfoRow(
                      label: 'Representative',
                      value: representative,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            AdminDashboardTile(
              title: 'View Reports',
              subtitle: 'Open all visit reports',
              icon: Icons.description_outlined,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AdminEntityReportsPage(
                      entityType: type,
                      entityName: name,
                      area: area,
                      representative: representative,
                    ),
                  ),
                );
              },
            ),

            AdminDashboardTile(
              title: 'View Gifts',
              subtitle: 'Open all gifts and reminders',
              icon: Icons.card_giftcard_outlined,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AdminEntityGiftsPage(
                      entityType: type,
                      entityName: name,
                    ),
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

class AdminEntityReportsPage extends StatefulWidget {
  final String entityType;
  final String entityName;
  final String area;
  final String representative;

  const AdminEntityReportsPage({
    super.key,
    required this.entityType,
    required this.entityName,
    required this.area,
    required this.representative,
  });

  @override
  State<AdminEntityReportsPage> createState() => _AdminEntityReportsPageState();
}

class _AdminEntityReportsPageState extends State<AdminEntityReportsPage> {
  String selectedPeriod = 'All';

  final List<Map<String, String>> reports = [
    {
      'date': '2026-07-24',
      'report':
          'Discussed the new product, current availability, and future follow-up requirements.',
    },
    {
      'date': '2026-07-12',
      'report':
          'Follow-up visit completed. The recipient requested additional promotional materials.',
    },
    {
      'date': '2026-06-28',
      'report':
          'Introduced the product and recorded initial feedback during the visit.',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final visibleReports = selectedPeriod == 'All'
        ? reports
        : reports.where((report) {
            return report['date']!.startsWith('2026-07');
          }).toList();

    return Scaffold(
      appBar: AppBar(title: Text('${widget.entityName} Reports')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _AdminInfoRow(label: 'Type', value: widget.entityType),
                  const Divider(),
                  _AdminInfoRow(label: 'Area', value: widget.area),
                  const Divider(),
                  _AdminInfoRow(
                    label: 'Representative',
                    value: widget.representative,
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All')),
              ButtonSegment(value: 'This Month', label: Text('This Month')),
            ],
            selected: {selectedPeriod},
            onSelectionChanged: (selection) {
              setState(() {
                selectedPeriod = selection.first;
              });
            },
          ),

          const SizedBox(height: 20),

          Text(
            '${visibleReports.length} Reports',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 12),

          if (visibleReports.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No reports found')),
              ),
            ),

          ...visibleReports.map(
            (report) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => AdminReportDetailsPage(
                        representative: widget.representative,
                        type: widget.entityType,
                        name: widget.entityName,
                        area: widget.area,
                        date: report['date']!,
                        report: report['report']!,
                      ),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const CircleAvatar(
                        child: Icon(Icons.description_outlined),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              report['date']!,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              report['report']!,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios, size: 16),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AdminEntityGiftsPage extends StatefulWidget {
  final String entityType;
  final String entityName;

  const AdminEntityGiftsPage({
    super.key,
    required this.entityType,
    required this.entityName,
  });

  @override
  State<AdminEntityGiftsPage> createState() => _AdminEntityGiftsPageState();
}

class _AdminEntityGiftsPageState extends State<AdminEntityGiftsPage> {
  String selectedStatus = 'All';

  final List<Map<String, String>> gifts = [
    {
      'gift': 'Product Samples',
      'date': '2026-07-24',
      'frequency': 'Monthly',
      'nextDate': '2026-08-24',
      'status': 'Upcoming',
      'representative': 'Ahmad Ali',
    },
    {
      'gift': 'Medical Notebook',
      'date': '2026-04-15',
      'frequency': 'Every 3 months',
      'nextDate': '2026-07-15',
      'status': 'Overdue',
      'representative': 'Ahmad Ali',
    },
    {
      'gift': 'Promotional Materials',
      'date': '2026-07-02',
      'frequency': 'One time',
      'nextDate': '-',
      'status': 'Completed',
      'representative': 'Ahmad Ali',
    },
  ];

  @override
  Widget build(BuildContext context) {
    final filteredGifts = gifts.where((gift) {
      return selectedStatus == 'All' || gift['status'] == selectedStatus;
    }).toList();

    return Scaffold(
      appBar: AppBar(title: Text('${widget.entityName} Gifts')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: CircleAvatar(
                child: Icon(
                  widget.entityType == 'Doctor'
                      ? Icons.medical_services_outlined
                      : Icons.local_pharmacy_outlined,
                ),
              ),
              title: Text(
                widget.entityName,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(widget.entityType),
            ),
          ),

          const SizedBox(height: 16),

          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All')),
              ButtonSegment(value: 'Upcoming', label: Text('Upcoming')),
              ButtonSegment(value: 'Overdue', label: Text('Overdue')),
              ButtonSegment(value: 'Completed', label: Text('Completed')),
            ],
            selected: {selectedStatus},
            onSelectionChanged: (selection) {
              setState(() {
                selectedStatus = selection.first;
              });
            },
          ),

          const SizedBox(height: 20),

          Text(
            '${filteredGifts.length} Gift Records',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 12),

          if (filteredGifts.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No gifts found')),
              ),
            ),

          ...filteredGifts.map(
            (gift) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const CircleAvatar(
                          child: Icon(Icons.card_giftcard_outlined),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            gift['gift']!,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Text(
                          gift['status']!,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    _AdminInfoRow(
                      label: 'Representative',
                      value: gift['representative']!,
                    ),
                    _AdminInfoRow(label: 'Delivered on', value: gift['date']!),
                    _AdminInfoRow(
                      label: 'Frequency',
                      value: gift['frequency']!,
                    ),
                    if (gift['nextDate'] != '-')
                      _AdminInfoRow(
                        label: 'Next reminder',
                        value: gift['nextDate']!,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DraftReportsPage extends StatefulWidget {
  const DraftReportsPage({super.key});
  @override
  State<DraftReportsPage> createState() => _DraftReportsPageState();
}

class _DraftReportsPageState extends State<DraftReportsPage> {
  String searchText = '';
  late Future<List<Map<String, dynamic>>> _drafts;

  @override
  void initState() {
    super.initState();
    _drafts = _loadDrafts();
  }

  Future<List<Map<String, dynamic>>> _loadDrafts() async {
    final response = await apiClient.get('/reports/drafts/');
    if (response.statusCode != 200) throw Exception();
    return (jsonDecode(response.body) as List<dynamic>)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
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
      _refresh();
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
          final query = searchText.trim().toLowerCase();
          final drafts = (snapshot.data ?? []).where((draft) {
            return (draft['customer_name']?.toString() ?? '')
                    .toLowerCase()
                    .contains(query) ||
                (draft['report']?.toString() ?? '').toLowerCase().contains(
                  query,
                );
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
                      final doctorId = draft['doctor'] as int?;
                      final pharmacyId = draft['pharmacy'] as int?;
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

class _LegacyAddAdminEntityPage extends StatefulWidget {
  final List<String> representatives;

  const _LegacyAddAdminEntityPage({required this.representatives});

  @override
  State<_LegacyAddAdminEntityPage> createState() =>
      _LegacyAddAdminEntityPageState();
}

class _LegacyAddAdminEntityPageState extends State<_LegacyAddAdminEntityPage> {
  final formKey = GlobalKey<FormState>();

  final nameController = TextEditingController();
  final areaController = TextEditingController();
  final additionalInfoController = TextEditingController();
  final phoneController = TextEditingController();
  final notSupportiveReasonController = TextEditingController();

  String selectedType = 'Doctor';
  String selectedRating = 'A';
  String selectedRepresentative = '';
  bool supportive = true;

  @override
  void initState() {
    super.initState();

    if (widget.representatives.isNotEmpty) {
      selectedRepresentative = widget.representatives.first;
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    areaController.dispose();
    additionalInfoController.dispose();
    phoneController.dispose();
    notSupportiveReasonController.dispose();

    super.dispose();
  }

  void _saveEntity() {
    if (!formKey.currentState!.validate()) {
      return;
    }

    if (selectedRepresentative.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select a representative')));

      return;
    }

    Navigator.pop<Map<String, String>>(context, {
      'type': selectedType,
      'name': nameController.text.trim(),
      'area': areaController.text.trim(),
      'rating': selectedRating,
      'supportive': supportive ? 'Yes' : 'No',
      'notSupportiveReason': supportive
          ? ''
          : notSupportiveReasonController.text.trim(),
      'representative': selectedRepresentative,
      'specialty': additionalInfoController.text.trim(),
      'phone': phoneController.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDoctor = selectedType == 'Doctor';

    return Scaffold(
      appBar: AppBar(title: Text(isDoctor ? 'Add Doctor' : 'Add Pharmacy')),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'Doctor',
                  label: Text('Doctor'),
                  icon: Icon(Icons.medical_services_outlined),
                ),
                ButtonSegment(
                  value: 'Pharmacy',
                  label: Text('Pharmacy'),
                  icon: Icon(Icons.local_pharmacy_outlined),
                ),
              ],
              selected: {selectedType},
              onSelectionChanged: (selection) {
                setState(() {
                  selectedType = selection.first;
                  additionalInfoController.clear();
                });
              },
            ),

            const SizedBox(height: 20),

            TextFormField(
              controller: nameController,
              decoration: InputDecoration(
                labelText: isDoctor ? 'Doctor name' : 'Pharmacy name',
                prefixIcon: Icon(
                  isDoctor
                      ? Icons.person_outline
                      : Icons.local_pharmacy_outlined,
                ),
                border: const OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Name is required';
                }

                return null;
              },
            ),

            const SizedBox(height: 16),

            TextFormField(
              controller: areaController,
              decoration: const InputDecoration(
                labelText: 'Area / Address',
                prefixIcon: Icon(Icons.location_on_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Area or address is required';
                }

                return null;
              },
            ),

            const SizedBox(height: 16),

            TextFormField(
              controller: additionalInfoController,
              decoration: InputDecoration(
                labelText: isDoctor ? 'Specialty' : 'Responsible pharmacist',
                prefixIcon: Icon(
                  isDoctor
                      ? Icons.medical_information_outlined
                      : Icons.person_outline,
                ),
                border: const OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return isDoctor
                      ? 'Specialty is required'
                      : 'Responsible pharmacist is required';
                }

                return null;
              },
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
            ),

            const SizedBox(height: 16),

            DropdownButtonFormField<String>(
              initialValue: selectedRating,
              decoration: const InputDecoration(
                labelText: 'Rating',
                prefixIcon: Icon(Icons.star_outline),
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'A+', child: Text('A+')),
                DropdownMenuItem(value: 'A', child: Text('A')),
                DropdownMenuItem(value: 'B', child: Text('B')),
                DropdownMenuItem(value: 'C', child: Text('C')),
              ],
              onChanged: (value) {
                if (value == null) {
                  return;
                }

                setState(() {
                  selectedRating = value;
                });
              },
            ),

            const SizedBox(height: 16),

            DropdownButtonFormField<String>(
              initialValue: selectedRepresentative.isEmpty
                  ? null
                  : selectedRepresentative,
              decoration: const InputDecoration(
                labelText: 'Assigned representative',
                prefixIcon: Icon(Icons.badge_outlined),
                border: OutlineInputBorder(),
              ),
              items: widget.representatives
                  .map(
                    (representative) => DropdownMenuItem(
                      value: representative,
                      child: Text(representative),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value == null) {
                  return;
                }

                setState(() {
                  selectedRepresentative = value;
                });
              },
            ),

            const SizedBox(height: 8),

            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Supportive'),
              subtitle: Text(
                supportive
                    ? 'This recipient supports the product'
                    : 'This recipient is not supportive',
              ),
              value: supportive,
              onChanged: (value) {
                setState(() {
                  supportive = value;

                  if (supportive) {
                    notSupportiveReasonController.clear();
                  }
                });
              },
            ),

            if (!supportive) ...[
              const SizedBox(height: 12),

              TextFormField(
                controller: notSupportiveReasonController,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Reason for not being supportive',
                  alignLabelWithHint: true,
                  prefixIcon: Icon(Icons.warning_amber_outlined),
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (!supportive && (value == null || value.trim().isEmpty)) {
                    return 'Reason is required';
                  }

                  return null;
                },
              ),
            ],

            const SizedBox(height: 24),

            FilledButton.icon(
              onPressed: _saveEntity,
              icon: const Icon(Icons.save_outlined),
              label: Text(isDoctor ? 'Save Doctor' : 'Save Pharmacy'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegacyEditAdminEntityPage extends StatefulWidget {
  final String type;
  final String name;
  final String area;
  final String rating;
  final String supportive;
  final String representative;
  final String additionalInfo;
  final String phone;
  final String notSupportiveReason;

  const _LegacyEditAdminEntityPage({
    required this.type,
    required this.name,
    required this.area,
    required this.rating,
    required this.supportive,
    required this.representative,
    required this.additionalInfo,
    required this.phone,
    required this.notSupportiveReason,
  });

  @override
  State<_LegacyEditAdminEntityPage> createState() =>
      _LegacyEditAdminEntityPageState();
}

class _LegacyEditAdminEntityPageState
    extends State<_LegacyEditAdminEntityPage> {
  final formKey = GlobalKey<FormState>();

  late final TextEditingController nameController;
  late final TextEditingController areaController;
  late final TextEditingController additionalInfoController;
  late final TextEditingController phoneController;
  late final TextEditingController notSupportiveReasonController;

  late String rating;
  late String representative;
  late bool supportive;

  @override
  void initState() {
    super.initState();

    nameController = TextEditingController(text: widget.name);

    areaController = TextEditingController(text: widget.area);

    additionalInfoController = TextEditingController(
      text: widget.additionalInfo,
    );

    phoneController = TextEditingController(text: widget.phone);

    notSupportiveReasonController = TextEditingController(
      text: widget.notSupportiveReason,
    );

    rating = widget.rating;
    representative = widget.representative;
    supportive = widget.supportive == 'Yes';
  }

  @override
  void dispose() {
    nameController.dispose();
    areaController.dispose();
    additionalInfoController.dispose();
    phoneController.dispose();
    notSupportiveReasonController.dispose();

    super.dispose();
  }

  void _saveChanges() {
    if (!formKey.currentState!.validate()) {
      return;
    }

    Navigator.pop<Map<String, String>>(context, {
      'type': widget.type,
      'name': nameController.text.trim(),
      'area': areaController.text.trim(),
      'rating': rating,
      'supportive': supportive ? 'Yes' : 'No',
      'notSupportiveReason': supportive
          ? ''
          : notSupportiveReasonController.text.trim(),
      'representative': representative,
      'specialty': additionalInfoController.text.trim(),
      'phone': phoneController.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDoctor = widget.type == 'Doctor';

    const representatives = ['Ahmad Ali', 'Omar Hassan', 'Khaled Mahmoud'];

    return Scaffold(
      appBar: AppBar(title: Text('Edit ${widget.type}')),
      body: Form(
        key: formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: nameController,
              decoration: InputDecoration(
                labelText: isDoctor ? 'Doctor name' : 'Pharmacy name',
                border: const OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Name is required';
                }

                return null;
              },
            ),

            const SizedBox(height: 16),

            TextFormField(
              controller: areaController,
              decoration: const InputDecoration(
                labelText: 'Area / Address',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Area or address is required';
                }

                return null;
              },
            ),

            const SizedBox(height: 16),

            TextFormField(
              controller: additionalInfoController,
              decoration: InputDecoration(
                labelText: isDoctor ? 'Specialty' : 'Responsible pharmacist',
                border: const OutlineInputBorder(),
              ),
            ),

            const SizedBox(height: 16),

            TextFormField(
              controller: phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                border: OutlineInputBorder(),
              ),
            ),

            const SizedBox(height: 16),

            DropdownButtonFormField<String>(
              initialValue: rating,
              decoration: const InputDecoration(
                labelText: 'Rating',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'A+', child: Text('A+')),
                DropdownMenuItem(value: 'A', child: Text('A')),
                DropdownMenuItem(value: 'B', child: Text('B')),
                DropdownMenuItem(value: 'C', child: Text('C')),
              ],
              onChanged: (value) {
                if (value == null) {
                  return;
                }

                setState(() {
                  rating = value;
                });
              },
            ),

            const SizedBox(height: 16),

            DropdownButtonFormField<String>(
              initialValue: representative,
              decoration: const InputDecoration(
                labelText: 'Assigned representative',
                border: OutlineInputBorder(),
              ),
              items: representatives
                  .map(
                    (item) => DropdownMenuItem(value: item, child: Text(item)),
                  )
                  .toList(),
              onChanged: (value) {
                if (value == null) {
                  return;
                }

                setState(() {
                  representative = value;
                });
              },
            ),

            const SizedBox(height: 8),

            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Supportive'),
              value: supportive,
              onChanged: (value) {
                setState(() {
                  supportive = value;

                  if (supportive) {
                    notSupportiveReasonController.clear();
                  }
                });
              },
            ),

            if (!supportive) ...[
              const SizedBox(height: 12),

              TextFormField(
                controller: notSupportiveReasonController,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Reason for not being supportive',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (!supportive && (value == null || value.trim().isEmpty)) {
                    return 'Reason is required';
                  }

                  return null;
                },
              ),
            ],

            const SizedBox(height: 24),

            FilledButton.icon(
              onPressed: _saveChanges,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }
}
