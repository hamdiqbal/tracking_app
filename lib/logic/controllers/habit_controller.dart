import 'package:get/get.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'auth_controller.dart';
import '../../data/models/habit_model.dart';
import '../../data/models/habit_progress_model.dart';
import '../../data/models/history_entry.dart';
import '../../data/services/firebase_service.dart';
import '../../data/constants/predefined_habits.dart';
import '../../presentation/widgets/app_snackbar.dart';

class HabitController extends GetxController {
  final FirebaseService _firebaseService = Get.find();
  final AuthController _authController = Get.find();
  final _uuid = const Uuid();
  StreamSubscription<List<Habit>>? _habitsSub;
  StreamSubscription<User?>? _authSub;
  
  final RxList<Habit> habits = <Habit>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool hasLoadedOnce = false.obs;
  final Rx<Habit?> selectedHabit = Rx<Habit?>(null);
  final Rx<DateTime> selectedDate = DateTime.now().obs;
  final RxMap<String, List<HabitProgress>> habitProgressMap = <String, List<HabitProgress>>{}.obs;
  final RxMap<String, Map<String, dynamic>> habitStatsMap = <String, Map<String, dynamic>>{}.obs;
  final RxList<HistoryEntry> historyEntries = <HistoryEntry>[].obs;

  @override
  void onInit() {
    super.onInit();
    loadHabits();
    _setupHabitsListener();
    _runMigration();
    _loadHistoryAndPrune();
    // Re-subscribe when auth state changes so we switch from anonymous to real UID
    _authSub = _authController.authStateChanges.listen((_) {
      _setupHabitsListener();
      loadHabits();
      _loadHistoryAndPrune();
    });
  }

  /// Delete all active (non-archived, non-completed) habits at once
  Future<bool> deleteAllActiveHabits() async {
    final toDelete = List<Habit>.from(activeHabits);
    if (toDelete.isEmpty) {
      showTopSnack('Nothing to delete', 'No active habits found', type: SnackType.warning);
      return true;
    }

    // Optimistic UI: remove all active habits locally first
    final backup = List<Habit>.from(habits);
    habits.removeWhere((h) => toDelete.any((d) => d.id == h.id));

    int success = 0;
    final failed = <Habit>[];
    try {
      for (final h in toDelete) {
        try {
          final ok = await _firebaseService.moveHabitToWaste(h.id);
          if (ok) {
            success++;
          } else {
            failed.add(h);
          }
        } catch (_) {
          failed.add(h);
        }
      }

      if (failed.isNotEmpty) {
        // Restore failed ones
        final successIds = toDelete.where((h) => !failed.any((f) => f.id == h.id)).map((h) => h.id).toSet();
        final restored = backup.where((h) => !successIds.contains(h.id)).toList();
        habits.assignAll(restored);
        showTopSnack('Partial delete', '$success deleted, ${failed.length} failed', type: SnackType.warning);
      } else {
        showTopSnack('Success', 'Deleted $success active habit(s)', type: SnackType.success);
      }

      // Refresh history silently 
      unawaited(_loadHistoryAndPrune());
      return failed.isEmpty;
    } catch (e) {
      habits.assignAll(backup);
      showTopSnack('Error', 'Failed to delete active habits: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  void _setupHabitsListener() {
    // Cancel previous subscription if any
    _habitsSub?.cancel();
    _habitsSub = _firebaseService.habitsStream().listen((habitsList) {
      habits.assignAll(habitsList);
    });
  }

  // Get habits for the selected date
  List<Habit> get habitsForSelectedDate {
    return habits.where((habit) {
      // Return habits that are either due on this date or have been completed on this date
      return habit.isCompletedForDate(selectedDate.value);
    }).toList();
  }

  // Get habits by category (excluding completed habits)
  Map<String, List<Habit>> get habitsByCategory {
    final Map<String, List<Habit>> result = {};
    
    for (final habit in habits) {
      if (habit.isArchived || habit.isCompleted) continue;
      
      result.putIfAbsent(habit.category, () => []).add(habit);
    }
    
    return result;
  }

  // Get only active (non-completed) habits for the habits page
  List<Habit> get activeHabits {
    return habits.where((habit) => !habit.isArchived && !habit.isCompleted && habit.progress < 100).toList();
  }

  // Get completed habits for the history page (either manually completed or 100% progress)
  List<Habit> get completedHabits {
    return habits.where((habit) => !habit.isArchived && (habit.isCompleted || habit.progress >= 100)).toList();
  }

  // Load all habits
  Future<void> loadHabits() async {
    try {
      // Only show shimmer on first load
      if (!hasLoadedOnce.value) {
        isLoading.value = true;
      }
      final result = await _firebaseService.getAllHabits();
      habits.assignAll(result);
      hasLoadedOnce.value = true;
    } catch (e) {
      showTopSnack('Error', 'Failed to load habits: ${e.toString()}', type: SnackType.error);
    } finally {
      isLoading.value = false;
    }
  }

  /// Delete all completed habits (shown in History page "Completed Habits" section)
  Future<bool> deleteAllCompletedHabits() async {
    // Snapshot of completed habits
    final toDelete = List<Habit>.from(completedHabits);
    if (toDelete.isEmpty) {
      showTopSnack('Nothing to delete', 'No completed habits found', type: SnackType.warning);
      return true;
    }

    // Optimistically remove them from the local list to update UI instantly
    final backup = List<Habit>.from(habits);
    habits.removeWhere((h) => toDelete.any((d) => d.id == h.id));

    int success = 0;
    final failed = <Habit>[];
    try {
      for (final h in toDelete) {
        try {
          final ok = await _firebaseService.moveHabitToWaste(h.id);
          if (ok) {
            success++;
          } else {
            failed.add(h);
          }
        } catch (_) {
          failed.add(h);
        }
      }

      // Restore any failures to the UI
      if (failed.isNotEmpty) {
        // Rebuild list: start from backup and remove only successfully deleted
        final successIds = toDelete.where((h) => !failed.any((f) => f.id == h.id)).map((h) => h.id).toSet();
        final restored = backup.where((h) => !successIds.contains(h.id)).toList();
        habits.assignAll(restored);
        showTopSnack('Partial delete', '${success} deleted, ${failed.length} failed', type: SnackType.warning);
      } else {
        showTopSnack('Success', 'Deleted $success completed habit(s)', type: SnackType.success);
      }

      // Refresh history silently (progress/history may change after deletes)
      unawaited(_loadHistoryAndPrune());
      return failed.isEmpty;
    } catch (e) {
      // On unexpected error, restore full backup
      habits.assignAll(backup);
      showTopSnack('Error', 'Failed to delete completed habits: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Create a new habit
  Future<bool> createHabit(Habit habit) async {
    try {
      final id = await _firebaseService.createHabit(habit);
      if (id.isNotEmpty) {
        return true;
      }
      return false;
    } catch (e) {
      showTopSnack('Error', 'Failed to create habit: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Update an existing habit
  Future<bool> updateHabit(Habit habit) async {
    try {
      return await _firebaseService.updateHabit(habit);
    } catch (e) {
      showTopSnack('Error', 'Failed to update habit: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Delete a habit
  Future<bool> deleteHabit(String id) async {
    // Optimistic UI update: remove locally first to avoid list reload/flicker
    final removedIndex = habits.indexWhere((h) => h.id == id);
    Habit? removed;
    if (removedIndex != -1) {
      removed = habits[removedIndex];
      habits.removeAt(removedIndex);
    }

    try {
      // Soft-delete in backend
      final ok = await _firebaseService.moveHabitToWaste(id);
      if (ok) {
        // Refresh history silently in background (no UI blocking)
        unawaited(_loadHistoryAndPrune());
        return true;
      }
      // Backend failed: restore UI state
      if (removed != null) {
        habits.insert(removedIndex.clamp(0, habits.length), removed);
      }
      return false;
    } catch (e) {
      // Error: restore UI and report
      if (removed != null) {
        habits.insert(removedIndex.clamp(0, habits.length), removed);
      }
      showTopSnack('Error', 'Failed to delete habit: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Restore a habit by its original ID (used for UNDO)
  Future<bool> restoreHabit(Habit habit) async {
    try {
      return await _firebaseService.restoreHabit(habit);
    } catch (e) {
      showTopSnack('Error', 'Failed to restore habit: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Toggle habit completion for a specific date
  Future<bool> toggleHabitCompletion(String habitId, DateTime date, {bool silent = false}) async {
    try {
      final isCompleted = await _firebaseService.isHabitCompletedOnDate(habitId, date);
      final success = await _firebaseService.recordHabitProgress(habitId, date, !isCompleted);
      
      if (success) {
        await loadHabitProgress(habitId);
        await loadHabitStats(habitId);
        
        // Check if habit should be auto-completed after progress update
        await _checkAndAutoCompleteHabit(habitId, silent: silent);
      }
      
      return success;
    } catch (e) {
      showTopSnack('Error', 'Failed to update habit completion: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Check if habit has reached 100% progress and auto-complete it
  Future<void> _checkAndAutoCompleteHabit(String habitId, {bool silent = false}) async {
    try {
      final habit = habits.firstWhereOrNull((h) => h.id == habitId);
      if (habit != null && habit.progress >= 100 && !habit.isCompleted) {
        await markHabitAsCompleted(habitId, silent: silent);
        if (!silent) {
          showTopSnack('Congratulations!', '${habit.title} completed! Moved to history.', type: SnackType.success);
        }
      }
    } catch (e) {
      // Silent fail for auto-completion check
    }
  }

  // Mark habit as fully completed (moves to history)
  Future<bool> markHabitAsCompleted(String habitId, {bool silent = false}) async {
    try {
      final habit = habits.firstWhereOrNull((h) => h.id == habitId);
      if (habit == null) return false;

      final completedHabit = habit.copyWith(
        isCompleted: true,
        updatedAt: DateTime.now(),
      );

      final success = await _firebaseService.updateHabit(completedHabit);
      if (success) {
        await loadHabits();
        if (!silent) {
          showTopSnack('Success', 'Habit marked as completed!', type: SnackType.success);
        }
      }
      
      return success;
    } catch (e) {
      showTopSnack('Error', 'Failed to mark habit as completed: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Mark habit as active again (moves back to habits page)
  Future<bool> markHabitAsActive(String habitId) async {
    try {
      final habit = habits.firstWhereOrNull((h) => h.id == habitId);
      if (habit == null) return false;

      final activeHabit = habit.copyWith(
        isCompleted: false,
        updatedAt: DateTime.now(),
      );

      final success = await _firebaseService.updateHabit(activeHabit);
      if (success) {
        await loadHabits();
        showTopSnack('Success', 'Habit moved back to active habits!', type: SnackType.success);
      }
      
      return success;
    } catch (e) {
      showTopSnack('Error', 'Failed to mark habit as active: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Get conflicting frequencies for a category
  List<String> getConflictingFrequencies(String category) {
    final activeHabitsInCategory = activeHabits.where((habit) => 
      habit.category.toLowerCase() == category.toLowerCase()).toList();
    
    if (activeHabitsInCategory.isEmpty) return [];
    
    List<String> conflicts = [];
    
    for (final habit in activeHabitsInCategory) {
      final frequency = habit.frequency?.toLowerCase() ?? '';
      
      switch (frequency) {
        case 'daily':
          // Daily conflicts with everything
          conflicts.addAll(['Daily', 'Weekly', 'Weekdays', 'Weekends']);
          break;
        case 'weekly':
          // Weekly conflicts with everything
          conflicts.addAll(['Daily', 'Weekly', 'Weekdays', 'Weekends']);
          break;
        case 'weekdays':
          // Weekdays conflicts with Daily, Weekly, and Weekdays
          conflicts.addAll(['Daily', 'Weekly', 'Weekdays']);
          break;
        case 'weekends':
          // Weekends conflicts with Daily, Weekly, and Weekends
          conflicts.addAll(['Daily', 'Weekly', 'Weekends']);
          break;
      }
    }
    
    return conflicts.toSet().toList(); // Remove duplicates
  }

  // Get available frequencies for a category (non-conflicting ones)
  List<String> getAvailableFrequencies(String category) {
    final activeHabitsInCategory = activeHabits.where((habit) => 
      habit.category.toLowerCase() == category.toLowerCase()).toList();
    
    if (activeHabitsInCategory.isEmpty) {
      return ['Daily', 'Weekly', 'Weekdays', 'Weekends'];
    }
    
    final allFrequencies = ['Daily', 'Weekly', 'Weekdays', 'Weekends'];
    final conflicts = getConflictingFrequencies(category);
    
    // Special case: if only weekdays exists, allow weekends
    final hasWeekdays = activeHabitsInCategory.any((h) => h.frequency?.toLowerCase() == 'weekdays');
    final hasWeekends = activeHabitsInCategory.any((h) => h.frequency?.toLowerCase() == 'weekends');
    
    if (hasWeekdays && !hasWeekends) {
      return ['Weekends'];
    }
    
    if (hasWeekends && !hasWeekdays) {
      return ['Weekdays'];
    }
    
    return allFrequencies.where((freq) => !conflicts.contains(freq)).toList();
  }

  // Load progress for a habit (last 30 days)
  Future<void> loadHabitProgress(String habitId) async {
    try {
      final progress = await _firebaseService.getLast30DaysProgress(habitId);
      habitProgressMap[habitId] = progress;
    } catch (_) {}
  }

  // Load aggregate stats for a habit
  Future<void> loadHabitStats(String habitId) async {
    try {
      final stats = await _firebaseService.getHabitStats(habitId);
      habitStatsMap[habitId] = stats;
    } catch (_) {}
  }

  // Helper
  bool _isSameDate(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  void selectHabit(Habit? habit) {
    selectedHabit.value = habit;
  }

  // Run one-time compatible migration to backfill exact fields
  void _runMigration() async {
    try {
      await _firebaseService.migrateExactFields();
    } catch (_) {}
  }

  Future<void> _loadHistoryAndPrune() async {
    try {
      // prune first
      await _firebaseService.pruneHistoryOlderThan30Days();
      // then load
      final entries = await _firebaseService.getLast30DaysHistory();
      historyEntries.assignAll(entries);
    } catch (_) {}
  }

  Future<void> refreshHistory() async {
    await _loadHistoryAndPrune();
  }

  /// Delete all history entries (UI-facing)
  Future<bool> deleteAllHistory() async {
    try {
      final ok = await _firebaseService.deleteAllHistory();
      if (ok) {
        await _loadHistoryAndPrune();
        showTopSnack('Success', 'All history deleted', type: SnackType.success);
      }
      return ok;
    } catch (e) {
      showTopSnack('Error', 'Failed to delete history: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  // Get habits for a specific day of the week
  List<Habit> getHabitsForDay(int dayIndex) {
    return habits.where((habit) {
      return dayIndex < habit.completedDays.length && habit.completedDays[dayIndex];
    }).toList();
  }

  // Get habits by frequency
  List<Habit> getHabitsByFrequency(String frequency) {
    return habits.where((habit) => habit.frequency == frequency).toList();
  }

  // Get habits with progress above a certain threshold
  List<Habit> getHabitsWithProgressAbove(int threshold) {
    return habits.where((habit) => habit.progress >= threshold).toList();
  }

  // Get current streak for a habit
  int getCurrentStreak(String habitId) {
    final habit = habits.firstWhereOrNull((h) => h.id == habitId);
    return habit?.currentStreak ?? 0;
  }

  // Calculate completion rate for a habit
  double getCompletionRate(String habitId) {
    final habit = habits.firstWhereOrNull((h) => h.id == habitId);
    if (habit == null || habit.completedDays.isEmpty) return 0.0;
    
    final completed = habit.completedDays.where((day) => day).length;
    return completed / habit.completedDays.length;
  }

  // Get the most recent completed date for a habit
  DateTime? getLastCompletedDate(String habitId) {
    final habit = habits.firstWhereOrNull((h) => h.id == habitId);
    if (habit == null || habit.completedDates.isEmpty) return null;
    return habit.completedDates.reduce((a, b) => a.isAfter(b) ? a : b);
    
    for (int i = habit.completedDays.length - 1; i >= 0; i--) {
      if (habit.completedDays[i]) {
        return DateTime.now().subtract(Duration(days: habit.completedDays.length - 1 - i));
      }
    }
    return null;
  }

  // Check if a habit is due today
  bool isHabitDueToday(String habitId) {
    final habit = habits.firstWhereOrNull((h) => h.id == habitId);
    if (habit == null) return false;
    
    final today = DateTime.now();
    final lastCompleted = getLastCompletedDate(habitId);
    
    // If never completed, it's due today if frequency matches
    if (lastCompleted == null) return true;
    
    // Check if already completed today
    if (_isSameDate(lastCompleted, today)) return false;
    
    // Check frequency
    switch (habit.frequency) {
      case 'Daily':
        return true;
      case 'Weekdays':
        return today.weekday >= DateTime.monday && today.weekday <= DateTime.friday;
      case 'Weekends':
        return today.weekday == DateTime.saturday || today.weekday == DateTime.sunday;
      case 'Weekly':
        final daysSinceLastCompletion = today.difference(lastCompleted).inDays;
        return daysSinceLastCompletion >= 7;
      default:
        return false;
    }
  }
}
