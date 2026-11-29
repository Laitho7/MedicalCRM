import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/api_response_parser.dart';

class ReportEvaluationPanel extends StatefulWidget {
  const ReportEvaluationPanel({
    super.key,
    required this.reportId,
    required this.report,
    required this.apiClient,
    required this.canEdit,
    this.onChanged,
  });

  final int reportId;
  final Map<String, dynamic> report;
  final ApiClient apiClient;
  final bool canEdit;
  final VoidCallback? onChanged;

  @override
  State<ReportEvaluationPanel> createState() => _ReportEvaluationPanelState();
}

class _ReportEvaluationPanelState extends State<ReportEvaluationPanel> {
  int? _rating;
  String? _evaluatorName;
  dynamic _evaluatedAt;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _readFromReport();
  }

  @override
  void didUpdateWidget(covariant ReportEvaluationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.report, widget.report)) _readFromReport();
  }

  void _readFromReport() {
    final rawRating = widget.report['evaluation_rating'];
    _rating = rawRating is num ? rawRating.toInt() : apiInt(rawRating);
    _evaluatorName = widget.report['evaluation_evaluator_name']?.toString();
    _evaluatedAt = widget.report['evaluation_evaluated_at'];
  }

  Future<void> _save(int? rating) async {
    if (!widget.canEdit || _saving) return;
    String? serverError;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.apiClient.patch(
        '/reports/${widget.reportId}/evaluation/',
        body: {'rating': rating},
      );
      if (response.statusCode != 200) {
        serverError = safeApiErrorMessage(
          response.statusCode,
          response.body,
          fallback: 'Could not save the report evaluation.',
        );
        throw Exception();
      }
      final data = decodeApiMap(response.body);
      if (!mounted) return;
      setState(() {
        _rating = apiInt(data['evaluation_rating']);
        _evaluatorName = data['evaluation_evaluator_name']?.toString();
        _evaluatedAt = data['evaluation_evaluated_at'];
        _saving = false;
      });
      widget.onChanged?.call();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = serverError ?? 'Could not save the report evaluation.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final evaluated = _rating != null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Report evaluation',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              evaluated ? '$_rating of 5 stars' : 'Not evaluated',
              key: const Key('report-evaluation-status'),
            ),
            if (_evaluatorName?.isNotEmpty == true) ...[
              const SizedBox(height: 4),
              Text('Evaluated by $_evaluatorName'),
            ],
            if (_evaluatedAt != null) ...[
              const SizedBox(height: 4),
              Text('Evaluated at ${_evaluatedAt.toString()}'),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              children: List.generate(5, (index) {
                final star = index + 1;
                return IconButton(
                  key: Key('report-evaluation-star-$star'),
                  onPressed: widget.canEdit && !_saving
                      ? () => _save(_rating == star ? null : star)
                      : null,
                  tooltip: '$star star${star == 1 ? '' : 's'}',
                  icon: Icon(
                    star <= (_rating ?? 0) ? Icons.star : Icons.star_border,
                  ),
                );
              }),
            ),
            if (widget.canEdit)
              TextButton(
                key: const Key('report-evaluation-clear'),
                onPressed: _saving || _rating == null
                    ? null
                    : () => _save(null),
                child: const Text('Clear evaluation'),
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (!widget.canEdit)
              const Text(
                'Only the general manager can change this evaluation.',
              ),
          ],
        ),
      ),
    );
  }
}
