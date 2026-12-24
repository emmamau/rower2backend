/// Niveaux de qualité de la connexion temps réel.
enum NetworkQualityLevel {
  good,
  degraded,
  poor,
  offline;

  bool get isCritical => this == NetworkQualityLevel.poor || this == NetworkQualityLevel.offline;
}

/// Instantané de qualité réseau exposé par [RealtimeSocketService].
class NetworkQualitySnapshot {
  final NetworkQualityLevel level;
  final int? latencyMs;
  final int? silenceMs;
  final bool isConnected;

  const NetworkQualitySnapshot({
    required this.level,
    this.latencyMs,
    this.silenceMs,
    required this.isConnected,
  });

  const NetworkQualitySnapshot.offline()
      : level = NetworkQualityLevel.offline,
        latencyMs = null,
        silenceMs = null,
        isConnected = false;

  static NetworkQualitySnapshot evaluate({
    required bool isConnected,
    required int? latencyMs,
    required int? lastPacketAtMs,
    required int nowMs,
  }) {
    if (!isConnected) {
      return const NetworkQualitySnapshot.offline();
    }
    final silenceMs = lastPacketAtMs != null ? (nowMs - lastPacketAtMs).clamp(0, 999999) : null;
    if ((silenceMs != null && silenceMs > 3000) || (latencyMs != null && latencyMs > 400)) {
      return NetworkQualitySnapshot(
        level: NetworkQualityLevel.poor,
        latencyMs: latencyMs,
        silenceMs: silenceMs,
        isConnected: true,
      );
    }
    if (latencyMs != null && latencyMs >= 150) {
      return NetworkQualitySnapshot(
        level: NetworkQualityLevel.degraded,
        latencyMs: latencyMs,
        silenceMs: silenceMs,
        isConnected: true,
      );
    }
    return NetworkQualitySnapshot(
      level: NetworkQualityLevel.good,
      latencyMs: latencyMs,
      silenceMs: silenceMs,
      isConnected: true,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is NetworkQualitySnapshot &&
        other.level == level &&
        other.latencyMs == latencyMs &&
        other.isConnected == isConnected;
  }

  @override
  int get hashCode => Object.hash(level, latencyMs, isConnected);
}
