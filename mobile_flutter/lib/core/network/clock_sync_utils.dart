/// Utilitaires purs de synchronisation d'horloge (Clock Sync) et de calcul
/// déterministe du compte à rebours / chrono de course basés sur startAtServerMs.
class ClockSyncSample {
  final int rttMs;
  final int offsetMs;

  const ClockSyncSample({
    required this.rttMs,
    required this.offsetMs,
  });
}

/// Calcule le RTT et le décalage d'horloge pour un aller-retour clock:ping / clock:pong :
/// - rtt = clientReceivedAt - clientSentAt
/// - estimatedServerNow = serverTimeMs + (rtt / 2)
/// - clockOffsetMs = estimatedServerNow - clientReceivedAt
ClockSyncSample computeClockOffsetSample({
  required int clientSentAt,
  required int serverTimeMs,
  required int clientReceivedAt,
}) {
  final rttMs = (clientReceivedAt - clientSentAt).clamp(0, 60000);
  final estimatedServerNow = serverTimeMs + (rttMs ~/ 2);
  final offsetMs = estimatedServerNow - clientReceivedAt;
  return ClockSyncSample(rttMs: rttMs, offsetMs: offsetMs);
}

/// Calcule la médiane d'une liste de décalages d'horloge (ms) pour filtrer les pics réseau.
int computeMedianClockOffsetMs(List<int> samples) {
  if (samples.isEmpty) return 0;
  final sorted = List<int>.from(samples)..sort();
  final mid = sorted.length ~/ 2;
  if (sorted.length.isOdd) {
    return sorted[mid];
  }
  return ((sorted[mid - 1] + sorted[mid]) / 2).round();
}

/// Retourne l'instant serveur synchronisé courant (ms) : DateTime.now() + clockOffsetMs.
int computeSyncedServerNowMs(int clockOffsetMs, {int? localNowMs}) {
  final now = localNowMs ?? DateTime.now().millisecondsSinceEpoch;
  return now + clockOffsetMs;
}

/// Calcule le nombre de secondes restantes affiché (5, 4, 3, 2, 1, 0) à partir de startAtServerMs.
int computeDeterministicCountdownSeconds(int startAtServerMs, int syncedServerNowMs) {
  final remainingMs = startAtServerMs - syncedServerNowMs;
  if (remainingMs <= 0) return 0;
  return (remainingMs / 1000.0).ceil();
}

/// Calcule le temps écoulé (secondes entières) depuis startAtServerMs, sans dérive.
int computeDeterministicElapsedSeconds(int startAtServerMs, int syncedServerNowMs) {
  final elapsedMs = syncedServerNowMs - startAtServerMs;
  if (elapsedMs <= 0) return 0;
  return elapsedMs ~/ 1000;
}

/// Parse un timestamp serveur (ms) à partir d'un payload REST ou WebSocket :
/// priorité à `startAtServerMs`, puis fallback ISO UTC (`lobbyEndsAt`, `startedAt`,
/// `startTime`, `scheduledStartAt`), puis fallback relatif `secondsRemaining`.
/// Retourne aussi `serverNowMs` s'il est présent afin d'initialiser l'offset d'horloge.
({int? serverNowMs, int? startAtServerMs}) extractTimingFromPayload(
  Map<String, dynamic> data, {
  required int syncedServerNowMs,
  int? fallbackCountdownSec,
  bool preferCountdownWhenPostRacePause = false,
}) {
  final details = data['details'] is Map
      ? Map<String, dynamic>.from(data['details'] as Map)
      : null;
  final raceObj = data['race'] is Map
      ? Map<String, dynamic>.from(data['race'] as Map)
      : null;

  final rawServerNow =
      data['serverNowMs'] ?? details?['serverNowMs'] ?? raceObj?['serverNowMs'];
  final int? serverNowMs =
      (rawServerNow is num && rawServerNow > 0) ? rawServerNow.toInt() : null;

  final isPostRacePause = data['isPostRacePause'] == true ||
      data['status']?.toString() == 'post_race_pause' ||
      raceObj?['status']?.toString() == 'post_race_pause';

  final effectiveNowMs = serverNowMs ?? syncedServerNowMs;

  if (preferCountdownWhenPostRacePause && isPostRacePause) {
    final rawPause = data['pauseRemainingSeconds'] ??
        data['secondsRemaining'] ??
        raceObj?['secondsRemaining'];
    if (rawPause is num && rawPause > 0) {
      return (
        serverNowMs: serverNowMs,
        startAtServerMs: effectiveNowMs + (rawPause.toDouble() * 1000).round(),
      );
    }
  }

  final rawStatus = (data['internalStatus'] ??
          raceObj?['internalStatus'] ??
          data['status'] ??
          raceObj?['status'] ??
          '')
      .toString()
      .toUpperCase();
  final isRunning = rawStatus == 'RUNNING' || rawStatus == 'IN_PROGRESS';
  final isCountdown = rawStatus == 'COUNTDOWN';
  final isFirstStrokeRoom =
      data['isSolo'] == true ||
      raceObj?['isSolo'] == true ||
      data['isBotDuel'] == true ||
      raceObj?['isBotDuel'] == true ||
      data['gameMode']?.toString() == 'solo' ||
      raceObj?['gameMode']?.toString() == 'solo' ||
      data['gameMode']?.toString() == 'bot_duel' ||
      raceObj?['gameMode']?.toString() == 'bot_duel';
  final isWaitingWithoutCountdown =
      !isRunning &&
      !isCountdown &&
      (data['waitingForHost'] == true ||
          isFirstStrokeRoom ||
          data['autoStart'] == false ||
          raceObj?['autoStart'] == false ||
          data['startMode']?.toString() == 'manual' ||
          raceObj?['startMode']?.toString() == 'manual');

  if (isWaitingWithoutCountdown) {
    return (serverNowMs: serverNowMs, startAtServerMs: null);
  }

  final rawStart = data['startAtServerMs'] ??
      details?['startAtServerMs'] ??
      raceObj?['startAtServerMs'];
  if (rawStart is num && rawStart > 0) {
    return (serverNowMs: serverNowMs, startAtServerMs: rawStart.toInt());
  }

  final isoCandidates = <dynamic>[
    details?['lobbyEndsAt'],
    details?['startedAt'],
    data['lobbyEndsAt'],
    data['scheduledStartAt'],
    raceObj?['scheduledStartAt'],
    data['startTime'],
    raceObj?['startTime'],
  ];
  for (final rawIso in isoCandidates) {
    if (rawIso != null) {
      final parsed = DateTime.tryParse(rawIso.toString());
      if (parsed != null) {
        return (
          serverNowMs: serverNowMs,
          startAtServerMs: parsed.toUtc().millisecondsSinceEpoch,
        );
      }
    }
  }

  if (fallbackCountdownSec != null && fallbackCountdownSec > 0) {
    return (
      serverNowMs: serverNowMs,
      startAtServerMs: effectiveNowMs + fallbackCountdownSec * 1000,
    );
  }

  return (serverNowMs: serverNowMs, startAtServerMs: null);
}
