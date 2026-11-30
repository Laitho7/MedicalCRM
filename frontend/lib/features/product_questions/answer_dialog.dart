import 'package:flutter/material.dart';

class AnswerDialog extends StatefulWidget {
  final Map<String, dynamic> question;
  final Future<int> Function(String answer, int version) save;
  const AnswerDialog({super.key, required this.question, required this.save});

  @override
  State<AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<AnswerDialog> {
  late final TextEditingController _answer = TextEditingController(
    text: widget.question['answer_text']?.toString() ?? '',
  );
  bool _saving = false;
  bool _conflict = false;
  String? _error;

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_answer.text.trim().isEmpty) {
      setState(() => _error = 'Enter an answer.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final status = await widget.save(
        _answer.text.trim(),
        widget.question['answer_version'] as int? ?? 0,
      );
      if (!mounted) return;
      if (status == 200) {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _conflict = status == 409;
        _error = _conflict
            ? 'This answer changed. Copy your draft if needed, cancel, then refresh before editing again.'
            : 'Answer was not saved. Your draft is still here. Please try again.';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Unable to save. Your draft is still here. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        widget.question['status'] == 'answered'
            ? 'Edit answer'
            : 'Answer question',
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.question['asking_representative_name']?.toString() ??
                  'Unknown representative',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(widget.question['question_text']?.toString() ?? ''),
            const SizedBox(height: 16),
            TextField(
              controller: _answer,
              enabled: !_saving,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'Answer',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving || _conflict ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save answer'),
        ),
      ],
    ),
  );
}
