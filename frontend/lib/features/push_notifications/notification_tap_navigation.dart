import 'package:flutter/material.dart';

/// Opens only the authenticated inbox. Push payloads never become route data.
class NotificationTapNavigation extends NavigatorObserver
    with WidgetsBindingObserver {
  NotificationTapNavigation({required this.pageBuilder, this.isSessionCurrent});

  static const routeName = '/notification-center';
  final WidgetBuilder pageBuilder;
  final bool Function(String session)? isSessionCurrent;
  GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final List<Route<dynamic>> _routes = [];
  final Map<Route<dynamic>, String?> _routeSessions = {};
  String? _session;
  bool _pending = false;
  bool _scheduled = false;
  int _generation = 0;

  void notificationOpened(Map<String, dynamic> _) {
    _pending = true;
    _schedule();
  }

  void authenticated(String session) {
    if (_session != null && _session != session) clearSession();
    _session = session;
    _schedule();
  }

  void clearSession() {
    _generation++;
    _session = null;
    _pending = false;
  }

  // A new MaterialApp after logout must not graft the old authenticated stack.
  void resetNavigator() {
    navigatorKey = GlobalKey<NavigatorState>();
    _routes.clear();
    _routeSessions.clear();
  }

  void _schedule() {
    if (!_pending || _scheduled) return;
    _scheduled = true;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (generation != _generation) {
        if (_pending) _schedule();
        return;
      }
      final state = navigatorKey.currentState;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (!_pending ||
          _session == null ||
          !(isSessionCurrent?.call(_session!) ?? true) ||
          state == null ||
          (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
        return;
      }
      _pending = false;
      for (final route in List<Route<dynamic>>.of(_routes)) {
        if (route.settings.name == routeName &&
            _routeSessions[route] != _session) {
          state.removeRoute(route);
        }
      }
      final existing = _routes.where((r) => r.settings.name == routeName);
      if (existing.isNotEmpty) {
        final target = existing.first;
        state.popUntil((route) => identical(route, target));
      } else {
        state.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: routeName),
            builder: pageBuilder,
          ),
        );
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) {
      _routes.clear();
      _routeSessions.clear();
    }
    _routes.add(route);
    _routeSessions[route] = _session;
    _schedule();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _routeSessions.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _routeSessions.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    _routeSessions.remove(oldRoute);
    if (newRoute != null) _routeSessions[newRoute] = _session;
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    }
    _schedule();
  }
}
