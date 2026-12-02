import 'dart:math' as math;

/// Calcule la vitesse cible (m/s) à partir des métriques FTMS / serveur.
double computeFtmsTargetSpeedMs({
  required int watts,
  required int split,
  required double spm,
  double? speedMs,
  required String status,
  required bool isBot,
}) {
  if (status == 'finished' || status == 'completed' || status == 'abandoned') {
    return 0.0;
  }
  if (speedMs != null && speedMs.isFinite && speedMs > 0) {
    return speedMs.clamp(0.0, 8.33);
  }
  if (watts > 0) {
    return math.min(
      8.33,
      math.pow(math.min(1200, watts) / 2.80, 1.0 / 3.0).toDouble(),
    );
  }
  if ((isBot || spm > 0) && split >= 60 && split <= 360) {
    return math.min(8.33, 500.0 / split);
  }
  return 0.0;
}

/// Lissage exponentiel indépendant du framerate.
double smoothExp(double current, double target, double dt, double rate) {
  if (dt <= 0 || rate <= 0) return current;
  final alpha = 1.0 - math.exp(-rate * dt);
  return current + (target - current) * alpha;
}

/// Avance d'un pas de simulation hydrodynamique (dead-reckoning + inertie de vitesse)
/// pour rendre la progression des kayaks fluide entre les paquets BLE / réseau.
({double displayDist, double currentSpeedMs}) stepBoatProgression({
  required double currentDisplayDist,
  required double targetPacketDist,
  required double currentSpeedMs,
  required double targetSpeedMs,
  required int watts,
  required int splitSec,
  required double spm,
  required String status,
  required bool isBot,
  required bool isRaceActive,
  required double targetRaceDistance,
  required double timeSincePacketSec,
  required double dt,
}) {
  final isFinished = status == 'finished' ||
      status == 'completed' ||
      (targetRaceDistance > 0 && targetPacketDist >= targetRaceDistance);
  if (isFinished) {
    final finalDist = targetRaceDistance > 0
        ? targetRaceDistance
        : math.max(currentDisplayDist, targetPacketDist);
    return (displayDist: finalDist, currentSpeedMs: 0.0);
  }

  if (status == 'abandoned') {
    return (
      displayDist: math.max(currentDisplayDist, targetPacketDist),
      currentSpeedMs: 0.0,
    );
  }

  if (!isRaceActive && targetPacketDist <= 0) {
    return (displayDist: 0.0, currentSpeedMs: 0.0);
  }

  if (dt <= 0) {
    return (displayDist: currentDisplayDist, currentSpeedMs: currentSpeedMs);
  }

  double desiredSpeedMs = targetSpeedMs > 0
      ? targetSpeedMs
      : computeFtmsTargetSpeedMs(
          watts: watts,
          split: splitSec,
          spm: spm,
          status: status,
          isBot: isBot,
        );

  // Décélération hydrodynamique douce après 4.0s sans nouveau paquet
  if (!isBot && timeSincePacketSec > 4.0) {
    final silenceOverSec = timeSincePacketSec - 4.0;
    desiredSpeedMs *= math.exp(-silenceOverSec * 0.75);
  }

  // Projection cinématique (dead-reckoning) entre paquets
  final maxProjectionSec = isBot ? 10.0 : 4.5;
  final projectedElapsedSec = math.min(maxProjectionSec, math.max(0.0, timeSincePacketSec));
  final projectedTargetDist = targetRaceDistance > 0
      ? math.min(targetRaceDistance, targetPacketDist + desiredSpeedMs * projectedElapsedSec)
      : targetPacketDist + desiredSpeedMs * projectedElapsedSec;

  final diff = targetPacketDist - currentDisplayDist;
  final trackingErrorM = projectedTargetDist - currentDisplayDist;
  final maxLeadOverProjectedM = math.max(2.0, desiredSpeedMs * 0.8);
  double effectiveTargetSpeedMs = desiredSpeedMs;

  if (trackingErrorM > 0) {
    if (effectiveTargetSpeedMs > 0) {
      final catchupBoost =
          math.min(effectiveTargetSpeedMs * 0.85 + 2.5, trackingErrorM * 1.35);
      effectiveTargetSpeedMs += catchupBoost;
    } else if (diff > 0) {
      effectiveTargetSpeedMs = math.max(0.35, math.min(8.0, diff * 2.2));
    }
  } else if (trackingErrorM < 0) {
    final leadM = -trackingErrorM;
    if (leadM >= maxLeadOverProjectedM) {
      effectiveTargetSpeedMs = 0.0;
    } else {
      final leadRatio = leadM / maxLeadOverProjectedM;
      effectiveTargetSpeedMs *= math.max(0.15, 1.0 - leadRatio * 0.85);
    }
  }

  // Inertie hydrodynamique sur la vitesse (filtre passe-bas continu)
  final safeSpeed = currentSpeedMs.isFinite ? currentSpeedMs : effectiveTargetSpeedMs;
  final speedResponseRate = effectiveTargetSpeedMs >= safeSpeed ? 6.5 : 4.5;
  final nextSpeed = math.max(0.0, smoothExp(safeSpeed, effectiveTargetSpeedMs, dt, speedResponseRate));

  double nextDist = currentDisplayDist + nextSpeed * dt;

  if (diff > 0 && diff <= 0.02 && desiredSpeedMs <= 0.05) {
    nextDist = targetPacketDist;
  }

  if (targetRaceDistance > 0 && targetPacketDist < targetRaceDistance) {
    final preFinishCap = math.max(targetPacketDist, targetRaceDistance - 0.2);
    nextDist = math.min(nextDist, preFinishCap);
  }

  // Le kayak ne recule jamais sur l'eau
  nextDist = math.max(currentDisplayDist, nextDist);

  if (targetRaceDistance > 0 && nextDist > targetRaceDistance) {
    nextDist = targetRaceDistance;
  }

  return (displayDist: nextDist, currentSpeedMs: nextSpeed);
}
