import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// Human review of player reports (#271, Apple 1.2). Reports never
/// auto-punish — this queue is where a person looks at each one and marks
/// a verdict. Sanctions (if any) are a separate manual act.
final _statusFilterProvider = StateProvider<String?>((ref) => 'open');

final _reportsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  final status = ref.watch(_statusFilterProvider);
  return ref.watch(adminApiProvider).listReports(status: status);
});

const _reasonLabels = {
  'harassment': 'Abusive chat',
  'inappropriate_name': 'Inappropriate name',
  'cheating': 'Cheating or teaming up',
  'spam': 'Spam (legacy)',
  'other': 'Something else',
};

class ModerationScreen extends ConsumerWidget {
  const ModerationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_reportsProvider);
    final filter = ref.watch(_statusFilterProvider);

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Player reports',
                  style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              SegmentedButton<String?>(
                segments: const [
                  ButtonSegment(value: 'open', label: Text('Open')),
                  ButtonSegment(value: 'reviewed', label: Text('Reviewed')),
                  ButtonSegment(value: 'actioned', label: Text('Actioned')),
                  ButtonSegment(value: 'dismissed', label: Text('Dismissed')),
                  ButtonSegment(value: null, label: Text('All')),
                ],
                selected: {filter},
                onSelectionChanged: (s) =>
                    ref.read(_statusFilterProvider.notifier).state = s.first,
              ),
              const SizedBox(width: 12),
              IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh),
                onPressed: () => ref.invalidate(_reportsProvider),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Failed to load: $e')),
              data: (reports) => reports.isEmpty
                  ? const Center(child: Text('No reports in this view.'))
                  : ListView.separated(
                      itemCount: reports.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) =>
                          _ReportRow(report: reports[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportRow extends ConsumerWidget {
  const _ReportRow({required this.report});
  final Map<String, dynamic> report;

  String _username(dynamic joined) {
    if (joined is Map && joined['username'] != null) {
      return joined['username'] as String;
    }
    return 'unknown';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reason = report['reason'] as String? ?? 'other';
    final status = report['status'] as String? ?? 'open';
    final detail = report['detail'] as String?;
    final openCount = report['target_open_reports'] as int? ?? 0;
    final created =
        (report['created_at'] as String? ?? '').replaceFirst('T', ' ');

    return ListTile(
      isThreeLine: detail != null && detail.isNotEmpty,
      leading: Tooltip(
        message: '$openCount open report(s) against this player',
        child: CircleAvatar(
          backgroundColor:
              openCount >= 3 ? Colors.red.shade100 : Colors.grey.shade200,
          child: Text('$openCount'),
        ),
      ),
      title: Text(
        '${_username(report['target'])} — ${_reasonLabels[reason] ?? reason}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text([
        'by ${_username(report['reporter'])}',
        'in ${report['context'] ?? '?'}',
        created.split('.').first,
        if (detail != null && detail.isNotEmpty) '\n“$detail”',
      ].join(' · ')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Chip(label: Text(status)),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Set status',
            onSelected: (s) async {
              await ref
                  .read(adminApiProvider)
                  .updateReportStatus(report['id'] as String, s);
              ref.invalidate(_reportsProvider);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'reviewed', child: Text('Mark reviewed')),
              PopupMenuItem(value: 'actioned', child: Text('Mark actioned')),
              PopupMenuItem(value: 'dismissed', child: Text('Dismiss')),
              PopupMenuItem(value: 'open', child: Text('Reopen')),
            ],
            child: const Icon(Icons.more_vert),
          ),
        ],
      ),
    );
  }
}
