export type NetworkQualityLevel = 'good' | 'degraded' | 'poor' | 'offline';

export interface NetworkQualitySnapshot {
  level: NetworkQualityLevel;
  latencyMs: number | null;
  silenceMs: number | null;
  isConnected: boolean;
}

export function evaluateNetworkQuality(params: {
  isConnected: boolean;
  latencyMs: number | null;
  lastPacketAtMs: number | null;
  nowMs?: number;
}): NetworkQualitySnapshot {
  const { isConnected, latencyMs, lastPacketAtMs } = params;
  const nowMs = params.nowMs ?? Date.now();

  if (!isConnected) {
    return {
      level: 'offline',
      latencyMs: null,
      silenceMs: null,
      isConnected: false,
    };
  }

  const silenceMs = lastPacketAtMs !== null ? Math.max(0, nowMs - lastPacketAtMs) : null;

  if ((silenceMs !== null && silenceMs > 3000) || (latencyMs !== null && latencyMs > 400)) {
    return {
      level: 'poor',
      latencyMs,
      silenceMs,
      isConnected: true,
    };
  }

  if (latencyMs !== null && latencyMs >= 150) {
    return {
      level: 'degraded',
      latencyMs,
      silenceMs,
      isConnected: true,
    };
  }

  return {
    level: 'good',
    latencyMs,
    silenceMs,
    isConnected: true,
  };
}
