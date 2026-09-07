import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/api_response_parser.dart';
import 'customer_import_models.dart';

const int customerImportMaxBytes = 10 * 1024 * 1024;

class SelectedImportFile {
  const SelectedImportFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

typedef CustomerImportFilePicker = Future<SelectedImportFile?> Function();

Future<SelectedImportFile?> pickCustomerImportFile() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['xlsx'],
  );
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  return SelectedImportFile(name: file.name, bytes: bytes);
}

class CustomerImportDashboardEntry extends StatelessWidget {
  const CustomerImportDashboardEntry({
    super.key,
    required this.role,
    required this.onTap,
  });

  final String role;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (role != 'general_manager') return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        key: const Key('customer-import-dashboard-entry'),
        onTap: onTap,
        leading: const CircleAvatar(child: Icon(Icons.upload_file_outlined)),
        title: const Text(
          'Import Data',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: const Text(
          'Preview and import doctors and pharmacies from Excel',
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      ),
    );
  }
}

class CustomerImportPage extends StatefulWidget {
  CustomerImportPage({
    super.key,
    ApiClient? client,
    CustomerImportFilePicker? filePicker,
  }) : client = client ?? apiClient,
       filePicker = filePicker ?? pickCustomerImportFile;

  final ApiClient client;
  final CustomerImportFilePicker filePicker;

  @override
  State<CustomerImportPage> createState() => _CustomerImportPageState();
}

class _CustomerImportPageState extends State<CustomerImportPage> {
  SelectedImportFile? _file;
  CustomerImportPreview? _preview;
  CustomerImportResult? _result;
  String? _error;
  bool _busy = false;

  Future<void> _chooseFile() async {
    if (_busy) return;
    try {
      final selected = await widget.filePicker();
      if (selected == null || !mounted) return;
      if (!selected.name.toLowerCase().endsWith('.xlsx')) {
        _showError('Only .xlsx Excel workbooks are supported.');
        return;
      }
      if (selected.bytes.isEmpty) {
        _showError('The selected file is empty.');
        return;
      }
      if (selected.bytes.length > customerImportMaxBytes) {
        _showError('The selected file exceeds the 10 MB upload limit.');
        return;
      }
      setState(() {
        _file = selected;
        _preview = null;
        _result = null;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      _showError(_friendlyException(error, 'Could not open the file picker.'));
    }
  }

  Future<void> _previewImport() async {
    final file = _file;
    if (file == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
      _result = null;
    });
    try {
      final response = await widget.client.multipartPost(
        '/imports/customers/preview/',
        filename: file.name,
        bytes: file.bytes,
      );
      if (!mounted) return;
      if (response.statusCode == 200 || response.statusCode == 400) {
        final preview = CustomerImportPreview.fromBody(response.body);
        setState(() => _preview = preview);
      } else {
        _showError(_responseMessage(response.statusCode, response.body));
      }
    } catch (error) {
      if (mounted) {
        _showError(_friendlyException(error, 'Could not preview the import.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmImport() async {
    final file = _file;
    final preview = _preview;
    if (file == null ||
        preview == null ||
        !preview.canImport ||
        _busy ||
        _result != null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm Import'),
        content: Text(
          'Import ${preview.pharmacies.ready} new pharmacies and '
          '${preview.doctors.ready} new doctors?\n\n'
          'Existing records will be skipped and will not be overwritten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.client.multipartPost(
        '/imports/customers/commit/',
        filename: file.name,
        bytes: file.bytes,
      );
      if (!mounted) return;
      if (response.statusCode == 200 || response.statusCode == 201) {
        setState(() => _result = CustomerImportResult.fromBody(response.body));
      } else if (response.statusCode == 400) {
        final validation = CustomerImportPreview.fromBody(response.body);
        setState(() => _preview = validation);
      } else {
        _showError(_responseMessage(response.statusCode, response.body));
      }
    } catch (error) {
      if (mounted) {
        _showError(_friendlyException(error, 'Could not complete the import.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startAnother() {
    setState(() {
      _file = null;
      _preview = null;
      _result = null;
      _error = null;
    });
  }

  void _showError(String message) {
    setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import Data')),
      body: CustomScrollView(
        key: const Key('customer-import-scroll-view'),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverList.list(
              children: [
                const Text(
                  'Choose an Excel workbook containing exactly two worksheets: '
                  'Pharmacies and Doctors. The entire workbook will be validated '
                  'before anything is imported.',
                ),
                const SizedBox(height: 16),
                if (_file == null)
                  _ChooseFileCard(onChoose: _busy ? null : _chooseFile),
                if (_file != null)
                  _SelectedFileCard(
                    file: _file!,
                    onChange: _busy ? null : _chooseFile,
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  _MessageCard(message: _error!, isError: true),
                ],
                if (_busy) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                ],
                if (_file != null && _result == null) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('preview-import-button'),
                    onPressed: _busy ? null : _previewImport,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: Text(_busy ? 'Working...' : 'Preview Import'),
                  ),
                ],
                if (_result != null) ...[
                  const SizedBox(height: 16),
                  _SuccessCard(result: _result!, onAnother: _startAnother),
                ],
                if (_preview != null && _result == null) ...[
                  const SizedBox(height: 20),
                  _SummarySection(preview: _preview!),
                  const SizedBox(height: 20),
                  _NewAreasSection(areas: _preview!.newAreas),
                  if (_preview!.errors.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Validation Errors',
                      style: _sectionStyle.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ],
            ),
          ),
          if (_preview != null &&
              _result == null &&
              _preview!.errors.isNotEmpty)
            _ValidationErrorsSliver(
              key: const Key('validation-error-list'),
              errors: _preview!.errors,
            ),
          if (_preview != null && _result == null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              sliver: SliverList.list(
                children: [
                  if (_preview!.canImport) ...[
                    FilledButton.icon(
                      key: const Key('confirm-import-button'),
                      onPressed: _busy ? null : _confirmImport,
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('Confirm Import'),
                    ),
                    const SizedBox(height: 24),
                  ],
                  const Text('Pharmacies', style: _sectionStyle),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          if (_preview != null && _result == null)
            _PreviewRowsSliver(
              key: const Key('pharmacy-preview-list'),
              rows: _preview!.pharmacyRows,
              doctors: false,
            ),
          if (_preview != null && _result == null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              sliver: SliverToBoxAdapter(
                child: const Text('Doctors', style: _sectionStyle),
              ),
            ),
          if (_preview != null && _result == null)
            _PreviewRowsSliver(
              key: const Key('doctor-preview-list'),
              rows: _preview!.doctorRows,
              doctors: true,
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
        ],
      ),
    );
  }
}

const _sectionStyle = TextStyle(fontSize: 20, fontWeight: FontWeight.bold);

class _ChooseFileCard extends StatelessWidget {
  const _ChooseFileCard({required this.onChoose});
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          const Icon(Icons.table_view_outlined, size: 42),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('choose-excel-file-button'),
            onPressed: onChoose,
            child: const Text('Choose Excel File'),
          ),
          const SizedBox(height: 8),
          const Text('.xlsx only • Maximum 10 MB'),
        ],
      ),
    ),
  );
}

class _SelectedFileCard extends StatelessWidget {
  const _SelectedFileCard({required this.file, required this.onChange});
  final SelectedImportFile file;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.description_outlined),
      title: Text(file.name),
      subtitle: Text(_formatBytes(file.bytes.length)),
      trailing: TextButton(onPressed: onChange, child: const Text('Change')),
    ),
  );
}

class _SummarySection extends StatelessWidget {
  const _SummarySection({required this.preview});
  final CustomerImportPreview preview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Summary', style: _sectionStyle),
      const SizedBox(height: 8),
      _SummaryCard(title: 'Pharmacies', summary: preview.pharmacies),
      _SummaryCard(title: 'Doctors', summary: preview.doctors),
    ],
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.title, required this.summary});
  final String title;
  final ImportCountSummary summary;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              Text('Total: ${summary.total}'),
              Text('Ready to import: ${summary.ready}'),
              Text('Already existing: ${summary.existing}'),
            ],
          ),
        ],
      ),
    ),
  );
}

class _NewAreasSection extends StatelessWidget {
  const _NewAreasSection({required this.areas});
  final List<String> areas;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('New Areas', style: _sectionStyle),
      const SizedBox(height: 8),
      if (areas.isEmpty) const Text('No new areas'),
      if (areas.isNotEmpty)
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: areas.map((area) => Chip(label: Text(area))).toList(),
        ),
    ],
  );
}

class _ValidationErrorsSliver extends StatelessWidget {
  const _ValidationErrorsSliver({super.key, required this.errors});
  final List<ImportValidationError> errors;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: SliverList.builder(
      itemCount: errors.length,
      itemBuilder: (context, index) {
        final error = errors[index];
        return Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: ListTile(
            leading: const Icon(Icons.error_outline),
            title: error.location.isEmpty ? null : Text(error.location),
            subtitle: Text(error.message),
          ),
        );
      },
    ),
  );
}

class _PreviewRowsSliver extends StatelessWidget {
  const _PreviewRowsSliver({
    super.key,
    required this.rows,
    required this.doctors,
  });
  final List<ImportPreviewRow> rows;
  final bool doctors;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text('No rows'),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, index) =>
            _PreviewRowCard(row: rows[index], doctors: doctors),
      ),
    );
  }
}

class _PreviewRowCard extends StatelessWidget {
  const _PreviewRowCard({required this.row, required this.doctors});
  final ImportPreviewRow row;
  final bool doctors;

  @override
  Widget build(BuildContext context) {
    final status = switch (row.status) {
      'ready' => ('Ready', Colors.green),
      'existing' => ('Existing', Colors.blueGrey),
      _ => ('Invalid', Theme.of(context).colorScheme.error),
    };
    return Card(
      child: ListTile(
        title: Text(
          row.name,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          'Source row ${row.sourceRow}\nArea: ${row.area}\n'
          'Representative: ${row.representative}'
          '${doctors && row.nearestPharmacy != null ? '\nNearest pharmacy: ${row.nearestPharmacy}' : ''}',
        ),
        trailing: Chip(
          label: Text(status.$1),
          side: BorderSide(color: status.$2),
        ),
      ),
    );
  }
}

class _SuccessCard extends StatelessWidget {
  const _SuccessCard({required this.result, required this.onAnother});
  final CustomerImportResult result;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.primaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Import completed successfully', style: _sectionStyle),
          const SizedBox(height: 12),
          const Text('Created', style: TextStyle(fontWeight: FontWeight.bold)),
          Text('Areas: ${result.areasCreated}'),
          Text('Pharmacies: ${result.pharmaciesCreated}'),
          Text('Doctors: ${result.doctorsCreated}'),
          const SizedBox(height: 12),
          const Text(
            'Skipped existing',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Text('Pharmacies: ${result.pharmaciesSkipped}'),
          Text('Doctors: ${result.doctorsSkipped}'),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const Key('import-another-file-button'),
            onPressed: onAnother,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Import Another File'),
          ),
        ],
      ),
    ),
  );
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, required this.isError});
  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) => Card(
    color: isError ? Theme.of(context).colorScheme.errorContainer : null,
    child: ListTile(
      leading: Icon(isError ? Icons.error_outline : Icons.info_outline),
      title: Text(message),
    ),
  );
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _friendlyException(Object error, String fallback) {
  if (error is ApiNetworkException) return error.message;
  if (error is ApiResponseFormatException ||
      error is FormatException ||
      error is TypeError) {
    return ApiResponseFormatException.message;
  }
  return fallback;
}

String _responseMessage(int statusCode, String body) {
  if (statusCode == 403) return 'Only the general manager can import data.';
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      final detail = decoded['detail'] ?? decoded['message'];
      if (detail is String && detail.trim().isNotEmpty) return detail;
    }
  } catch (_) {}
  return 'The server could not process the import (HTTP $statusCode).';
}
