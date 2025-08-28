import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/constants/colors.dart';
import '../../../core/constants/text_styles.dart';
import '../../../logic/controllers/habit_controller.dart';
import '../../../data/models/history_entry.dart';

class HistoryPage extends StatelessWidget {
  HistoryPage({super.key});

  final HabitController _habitController = Get.find();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: const Text('History', style: AppTextStyles.heading2),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Delete all history',
            icon: const Icon(Icons.delete_forever, color: AppColors.textSecondary),
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Delete all history?'),
                  content: const Text('This will permanently delete all history entries for the last 30 days. This action cannot be undone.'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              );

              if (confirmed == true) {
                await _habitController.deleteAllHistory();
              }
            },
          ),
        ],
      ),
      body: Obx(() => RefreshIndicator(
            onRefresh: _habitController.refreshHistory,
            color: AppColors.primary,
            child: _buildBody(context),
          )),
    );
  }

  Widget _buildBody(BuildContext context) {
    final entries = _habitController.historyEntries;
    if (entries.isEmpty) {
      final bottomPad = MediaQuery.of(context).viewPadding.bottom + 80.0;
      return ListView(
        padding: EdgeInsets.only(bottom: bottomPad),
        children: const [
          SizedBox(height: 80),
          Center(
            child: Text(
              'No history in the last 30 days',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 16),
            ),
          ),
        ],
      );
    }
    final bottomPad = MediaQuery.of(context).viewPadding.bottom + 80.0;
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
      itemCount: entries.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final e = entries[index];
        return _historyTile(e);
      },
    );
  }

  Widget _historyTile(HistoryEntry e) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.history, color: AppColors.primary.withOpacity(0.9)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(e.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textPrimary), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text(
                  '${_fmt(e.startDate)}  —  ${_fmt(e.endDate)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.primary.withOpacity(0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(e.category, style: const TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  String _fmt(DateTime d) {
    final y = d.year.toString();
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }
}
