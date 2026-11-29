import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/api_response_parser.dart';

typedef CelebrationReportOpener =
    Future<void> Function(BuildContext context, int reportId);

class ReportCelebrationService with WidgetsBindingObserver {
  ReportCelebrationService({
    required this.apiClient,
    required this.navigatorKeyProvider,
    required this.onViewReport,
  });

  final ApiClient apiClient;
  final GlobalKey<NavigatorState> Function() navigatorKeyProvider;
  final CelebrationReportOpener onViewReport;
  final List<Map<String, dynamic>> _queue = [];
  final Set<int> _queuedIds = <int>{};
  String? _sessionToken;
  String? _role;
  int _generation = 0;
  bool _checking = false;
  bool _dialogOpen = false;
  BuildContext? _dialogContext;

  void startSession(String token, String role) {
    if (_sessionToken != token || _role != role) {
      _generation++;
      _closeDialog();
      _queue.clear();
      _queuedIds.clear();
      _dialogOpen = false;
    }
    _sessionToken = token;
    _role = role;
    if (role == 'representative') unawaited(checkPending());
  }

  void endSession() {
    _generation++;
    _closeDialog();
    _sessionToken = null;
    _role = null;
    _queue.clear();
    _queuedIds.clear();
    _dialogOpen = false;
  }

  void _closeDialog() {
    final context = _dialogContext;
    if (context != null && context.mounted) {
      Navigator.of(context).pop();
    }
    _dialogContext = null;
    _dialogOpen = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _role == 'representative') {
      unawaited(checkPending());
    }
  }

  Future<void> checkPending() async {
    final token = _sessionToken;
    final generation = _generation;
    if (token == null || _role != 'representative' || _checking) return;
    _checking = true;
    try {
      final response = await apiClient.get('/celebrations/pending/');
      if (generation != _generation || token != _sessionToken) return;
      if (response.statusCode != 200) return;
      final decoded = decodeApiJson(response.body);
      final events = decodeApiList(decoded);
      for (final event in events) {
        final id = apiInt(event['id']);
        if (id != null && !_queuedIds.contains(id)) {
          _queuedIds.add(id);
          _queue.add(event);
        }
      }
      _presentNext(generation);
    } catch (_) {
      // A later resume or session check retries without consuming anything.
    } finally {
      _checking = false;
      if (_sessionToken != token && _role == 'representative') {
        unawaited(checkPending());
      }
    }
  }

  void _presentNext(int generation) {
    if (generation != _generation || _dialogOpen || _queue.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (generation != _generation || _dialogOpen || _queue.isEmpty) return;
      final state = navigatorKeyProvider().currentState;
      final context = navigatorKeyProvider().currentContext;
      if (state == null || context == null) {
        _presentNext(generation);
        return;
      }
      final event = _queue.first;
      _dialogOpen = true;
      final action = await showDialog<CelebrationDialogAction>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          _dialogContext = dialogContext;
          return ReportCelebrationDialog(event: event);
        },
      );
      _dialogContext = null;
      _dialogOpen = false;
      if (generation != _generation) return;
      final id = apiInt(event['id']);
      if (id == null) {
        _drop(event);
        _presentNext(generation);
        return;
      }
      final ack = await apiClient.post('/celebrations/$id/acknowledge/');
      if (generation != _generation) return;
      if (ack.statusCode != 200) {
        final currentContext = navigatorKeyProvider().currentContext;
        if (currentContext != null && currentContext.mounted) {
          ScaffoldMessenger.of(currentContext).showSnackBar(
            const SnackBar(content: Text('Could not acknowledge celebration.')),
          );
        }
        _presentNext(generation);
        return;
      }
      _drop(event);
      if (action == CelebrationDialogAction.view &&
          event['report_available'] == true) {
        final reportId = apiInt(event['report_id']);
        if (reportId != null) {
          final currentContext = navigatorKeyProvider().currentContext;
          if (currentContext != null && currentContext.mounted) {
            await onViewReport(currentContext, reportId);
          }
        }
      }
      _presentNext(generation);
    });
  }

  void _drop(Map<String, dynamic> event) {
    final id = apiInt(event['id']);
    _queue.remove(event);
    if (id != null) _queuedIds.remove(id);
  }
}

enum CelebrationDialogAction { dismiss, view }

class ReportCelebrationDialog extends StatefulWidget {
  const ReportCelebrationDialog({super.key, required this.event});

  final Map<String, dynamic> event;

  @override
  State<ReportCelebrationDialog> createState() =>
      _ReportCelebrationDialogState();
}

class _ReportCelebrationDialogState extends State<ReportCelebrationDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_reducedMotion == reducedMotion &&
        (_controller.isAnimating || reducedMotion)) {
      return;
    }
    _reducedMotion = reducedMotion;
    if (!reducedMotion) {
      _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final available = widget.event['report_available'] == true;
    final customer = widget.event['customer_name']?.toString();
    final type = widget.event['customer_type']?.toString();
    final visitDate = widget.event['visit_date']?.toString();
    final excerpt = widget.event['report_excerpt']?.toString();
    return AlertDialog(
      key: const Key('report-celebration-dialog'),
      title: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            height: 64,
            child: _reducedMotion
                ? const CustomPaint(painter: _CelebrationPainter(progress: .5))
                : AnimatedBuilder(
                    animation: _controller,
                    builder: (_, _) => CustomPaint(
                      painter: _CelebrationPainter(progress: _controller.value),
                    ),
                  ),
          ),
          const Text('Celebration!'),
        ],
      ),
      content: SingleChildScrollView(
        child: available
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    customer ?? 'Customer',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (type != null)
                    Text(type == 'pharmacy' ? 'Pharmacy' : 'Doctor'),
                  if (visitDate != null) ...[
                    const SizedBox(height: 8),
                    Text('Visit date: $visitDate'),
                  ],
                  if (excerpt?.isNotEmpty == true) ...[
                    const SizedBox(height: 12),
                    Text(excerpt!),
                  ],
                ],
              )
            : const Text('This report is no longer available.'),
      ),
      actions: [
        if (available)
          TextButton(
            key: const Key('celebration-view-report'),
            onPressed: () =>
                Navigator.of(context).pop(CelebrationDialogAction.view),
            child: const Text('View report'),
          ),
        FilledButton(
          key: const Key('celebration-dismiss'),
          onPressed: () =>
              Navigator.of(context).pop(CelebrationDialogAction.dismiss),
          child: const Text('Dismiss'),
        ),
      ],
    );
  }
}

class _CelebrationPainter extends CustomPainter {
  const _CelebrationPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()..strokeWidth = 2;
    for (var index = 0; index < 18; index++) {
      final angle = (math.pi * 2 * index) / 18;
      final radius = 12 + 18 * ((progress + index / 18) % 1);
      final end =
          center + Offset(math.cos(angle) * radius, math.sin(angle) * radius);
      paint.color = Colors.primaries[index % Colors.primaries.length];
      canvas.drawLine(center, end, paint);
      canvas.drawCircle(end, 2.5, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CelebrationPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
