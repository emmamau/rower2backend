import 'dart:convert';
import '../../../core/storage/secure_storage_service.dart';
import '../models/race_session_state.dart';

/// Persiste localement (par utilisateur + raceId) la consommation unique des
/// écrans de fin de course (célébration « BRAVO ! » / FX 3D et modale de classement),
/// avec purge automatique > 7 jours et plafond à 100 entrées.
class RaceEndStateStore {
  static const String _celebratedPrefix = 'rower_celebrated_races_v1';
  static const String _dismissedLbPrefix = 'rower_dismissed_leaderboards_v1';
  static const Duration retention = Duration(days: 7);
  static const int maxEntries = 100;

  final SecureStorageService _storage;

  RaceEndStateStore(this._storage);

  static String _scopeSuffix(String? userId) {
    final clean = (userId ?? '').trim();
    if (clean.isEmpty || clean.toLowerCase() == 'guest') {
      return 'global';
    }
    return 'u_$clean';
  }

  static String _buildKey(String prefix, String? userId) {
    return '$prefix:${_scopeSuffix(userId)}';
  }

  static Map<String, int> _pruneMap(Map<String, dynamic> raw, int nowMs) {
    final cutoff = nowMs - retention.inMilliseconds;
    final entries = <MapEntry<String, int>>[];
    for (final entry in raw.entries) {
      if (entry.key.isEmpty) continue;
      final val = entry.value;
      final ts = val is num ? val.toInt() : 0;
      if (ts >= cutoff && ts <= nowMs + 60000) {
        entries.add(MapEntry(entry.key, ts));
      }
    }
    entries.sort((a, b) => b.value.compareTo(a.value));
    final limited = entries.take(maxEntries);
    return {for (final e in limited) e.key: e.value};
  }

  Future<Map<String, int>> _readPrunedMap(String key, int nowMs) async {
    try {
      final rawText = await _storage.readValue(key);
      if (rawText == null || rawText.isEmpty) return {};
      final decoded = jsonDecode(rawText);
      if (decoded is! Map<String, dynamic>) return {};
      return _pruneMap(decoded, nowMs);
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeEntry(String key, String raceId, int nowMs) async {
    if (raceId.isEmpty) return;
    try {
      final map = await _readPrunedMap(key, nowMs);
      map[raceId] = nowMs;
      final pruned = _pruneMap(map, nowMs);
      await _storage.writeValue(key, jsonEncode(pruned));
    } catch (_) {
      // Ignorer les erreurs de stockage en contexte restreint/test
    }
  }

  Future<bool> hasRaceCelebrated(
    String? raceId,
    String? userId, {
    DateTime? now,
  }) async {
    final cleanId = (raceId ?? '').trim();
    if (cleanId.isEmpty) return false;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final map = await _readPrunedMap(_buildKey(_celebratedPrefix, userId), nowMs);
    return map.containsKey(cleanId);
  }

  Future<void> markRaceCelebrated(
    String? raceId,
    String? userId, {
    DateTime? now,
  }) async {
    final cleanId = (raceId ?? '').trim();
    if (cleanId.isEmpty) return;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await _writeEntry(_buildKey(_celebratedPrefix, userId), cleanId, nowMs);
  }

  Future<bool> hasLeaderboardDismissed(
    String? raceId,
    String? userId, {
    DateTime? now,
  }) async {
    final cleanId = (raceId ?? '').trim();
    if (cleanId.isEmpty) return false;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final map = await _readPrunedMap(_buildKey(_dismissedLbPrefix, userId), nowMs);
    return map.containsKey(cleanId);
  }

  Future<void> markLeaderboardDismissed(
    String? raceId,
    String? userId, {
    DateTime? now,
  }) async {
    final cleanId = (raceId ?? '').trim();
    if (cleanId.isEmpty) return;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await _writeEntry(_buildKey(_dismissedLbPrefix, userId), cleanId, nowMs);
  }
}

const Set<String> _abandonedStatuses = {'abandoned', 'dnf', 'quit', 'cancelled'};
const Set<String> _finishedStatuses = {'finished', 'completed'};

bool isParticipantAbandonedStatus(String? status) {
  return _abandonedStatuses.contains((status ?? '').trim().toLowerCase());
}

bool isParticipantEligibleForFinishFx(
  String? status,
  double dist,
  int targetDistance,
) {
  if (isParticipantAbandonedStatus(status)) return false;
  final normalized = (status ?? '').trim().toLowerCase();
  if (_finishedStatuses.contains(normalized)) return true;
  return targetDistance > 0 && dist >= targetDistance;
}

bool shouldAutoTriggerPodiumModal({
  required RaceSessionState sessionState,
  required bool isOffline,
  required bool isCurrentRoute,
  required bool showPodiumModal,
  required bool podiumTriggerScheduled,
  required bool wasHydratedAsEnded,
  required bool hasDismissedLeaderboard,
}) {
  if (isOffline || !isCurrentRoute) return false;
  if (showPodiumModal || podiumTriggerScheduled) return false;
  if (sessionState.isDnf || sessionState.isAbandoned) return false;
  if (!sessionState.isFinished) return false;
  if (wasHydratedAsEnded || hasDismissedLeaderboard) return false;
  return true;
}
