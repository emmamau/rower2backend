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
