import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../models/offline_activity.dart';

final offlineHistoryProvider =
    StateNotifierProvider<OfflineHistoryNotifier, List<OfflineActivity>>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  return OfflineHistoryNotifier(storage);
});

class OfflineHistoryNotifier extends StateNotifier<List<OfflineActivity>> {
  static const String _storageKey = 'offline_activities_history';
  final SecureStorageService _storage;

  OfflineHistoryNotifier(this._storage) : super(const []) {
    load();
  }

  Future<void> load() async {
    try {
      final raw = await _storage.readString(_storageKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final items = decoded
            .whereType<Map>()
            .map((e) => OfflineActivity.fromJson(Map<String, dynamic>.from(e)))
            .toList()
          ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
        if (mounted) {
          state = items;
        }
      }
    } catch (_) {}
  }

  Future<void> _persist(List<OfflineActivity> items) async {
    try {
      final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
      await _storage.writeString(_storageKey, encoded);
    } catch (_) {}
  }

  Future<void> addActivity(OfflineActivity activity) async {
    if (activity.durationSeconds <= 0 && activity.distanceMeters <= 0) {
      return;
    }
    final next = [activity, ...state];
    state = next;
    await _persist(next);
  }

  Future<void> deleteActivity(String id) async {
    final next = state.where((a) => a.id != id).toList();
    state = next;
    await _persist(next);
  }

  Future<void> clearAll() async {
    state = const [];
    await _persist(const []);
  }
}
