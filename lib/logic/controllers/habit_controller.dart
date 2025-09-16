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
          if (h.id.isEmpty) {
            // Local-only habit, remove locally
            continue;
          }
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
          if (h.id.isEmpty) continue;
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
  // Hard-delete in backend (permanent)
  final ok = await _firebaseService.deleteHabit(id);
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

  /// Soft-delete a habit by moving it to waste and removing it from the local list
  /// only after the backend operation succeeds. Returns true on success.
  Future<bool> softDeleteHabit(String id) async {
    if (id.isEmpty) {
      showTopSnack('Error', 'Invalid habit id', type: SnackType.error);
      return false;
    }
    try {
      final ok = await _firebaseService.moveHabitToWaste(id);
      if (ok) {
        final removedIndex = habits.indexWhere((h) => h.id == id);
        if (removedIndex != -1) {
          habits.removeAt(removedIndex);
        }
        // Refresh history in background
        unawaited(_loadHistoryAndPrune());
        return true;
      }
      return false;
    } catch (e) {
      showTopSnack('Error', 'Failed to delete habit: ${e.toString()}', type: SnackType.error);
      return false;
    }
  }

  /// Remove locally if habit has no backend id, otherwise perform soft delete.
  /// Returns true on success. This helps handle cases where a habit hasn't been
  /// persisted yet and therefore has an empty id.
  Future<bool> deleteOrRemoveHabit(Habit habit) async {
    print('🔍 deleteOrRemoveHabit called for habit id=${habit.id} title=${habit.title}');
    
    // For non-persisted habits, just remove from local list
    if (habit.id.isEmpty) {
      print('🔄 Habit has no ID, attempting local removal');
      
      // Try to find the habit by reference or by matching properties
      final idx = habits.indexWhere((h) => 
        identical(h, habit) || 
        (h.title == habit.title && 
         h.createdAt?.isAtSameMomentAs(habit.createdAt ?? DateTime.now()) == true &&
         h.category == habit.category));
      
      if (idx == -1) {
        print('🔍 Could not find exact match, trying heuristic match');
        // Try a more lenient match if exact match fails
        final heuristic = habits.indexWhere((h) => 
          h.title == habit.title && 
          (h.createdAt?.isAtSameMomentAs(habit.createdAt ?? DateTime.now()) == true));
        
        if (heuristic != -1) {
          print('✅ Found heuristic match at index $heuristic, removing');
          habits.removeAt(heuristic);
          update(); // Force UI update
          return true;
        }
        
        print('❌ Could not find habit to remove locally');
        showTopSnack('Error', 'Could not find habit to remove', type: SnackType.error);
        return false;
      }
      
      print('✅ Found exact match at index $idx, removing');
      habits.removeAt(idx);
      update(); // Force UI update
      return true;
    }

    // For persisted habits, perform a hard delete to remove from Firestore
    try {
      print('🗑️ Attempting hard delete for id=${habit.id}');
      
      // First remove from local list to provide immediate feedback
      final localIndex = habits.indexWhere((h) => h.id == habit.id);
      if (localIndex != -1) {
        habits.removeAt(localIndex);
        update(); // Update UI immediately
      }
      
      // Then perform the actual deletion
      final hardOk = await _firebaseService.deleteHabit(habit.id);
      
      if (hardOk) {
        print('✅ Successfully deleted habit ${habit.id} from Firestore');
        // Refresh history to update any related data
        unawaited(_loadHistoryAndPrune());
        return true;
      }
      
      // If hard delete fails, try moving to waste as fallback
      print('⚠️ Hard delete failed for id=${habit.id}, attempting move to waste');
      final wasteOk = await _firebaseService.moveHabitToWaste(habit.id);
      
      if (wasteOk) {
        print('✅ Successfully moved habit ${habit.id} to waste');
        // Refresh history to update any related data
        unawaited(_loadHistoryAndPrune());
        return true;
      }
      
      // If both deletion methods fail, show error and re-add to list if needed
      if (localIndex != -1) {
        habits.insert(localIndex, habit);
        update(); // Update UI to show the habit again
      }
      
      print('❌ All deletion attempts failed for habit ${habit.id}');
      showTopSnack('Error', 'Failed to remove habit permanently', type: SnackType.error);
      return false;
      
    } catch (e, stackTrace) {
      // Log detailed error
      print('❌ Error in deleteOrRemoveHabit for id=${habit.id}:');
      print('Error: $e');
      print('Stack trace: $stackTrace');
      
      // Show user-friendly error
      showTopSnack('Error', 'Failed to delete habit. Please try again.', type: SnackType.error);
      return false;
    }
  }

  /// Restore a locally-removed habit (not yet persisted) or call the
  /// existing restore API for persisted habits.
  Future<bool> restoreLocalHabit(Habit habit) async {
    if (habit.id.isEmpty) {
      // Re-insert at the start for visibility
      habits.insert(0, habit);
      return true;
    }
    return await restoreHabit(habit);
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
