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

/// Facteur de boost de démarrage (0.0 à 1.0) sur les 18 premiers mètres de la course
/// afin d'éliminer la sensation de kayak figé sur la ligne de départ, notamment en
/// estimation poignet Garmin. S'amortit linéairement jusqu'à 0 à 18 m.
double computeLaunchBoostFactor({
  required double currentDisplayDist,
  required double targetSpeedMs,
  required bool isRaceActive,
  required String status,
}) {
  if (!isRaceActive ||
      status == 'finished' ||
      status == 'completed' ||
      status == 'abandoned' ||
      targetSpeedMs <= 0.15) {
    return 0.0;
  }
  const launchZoneM = 18.0;
  if (currentDisplayDist >= launchZoneM) {
    return 0.0;
  }
  return ((launchZoneM - math.max(0.0, currentDisplayDist)) / launchZoneM)
      .clamp(0.0, 1.0);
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

  double baseSpeedMs = targetSpeedMs > 0
      ? targetSpeedMs
      : computeFtmsTargetSpeedMs(
          watts: watts,
          split: splitSec,
          spm: spm,
          status: status,
          isBot: isBot,
        );
  double desiredSpeedMs = baseSpeedMs;

  // Décélération hydrodynamique douce après 2.0s sans nouveau paquet
  const coastHoldSec = 2.0;
  const coastDecayRate = 0.65;
  if (!isBot && timeSincePacketSec > coastHoldSec) {
    final silenceOverSec = timeSincePacketSec - coastHoldSec;
    desiredSpeedMs = baseSpeedMs * math.exp(-silenceOverSec * coastDecayRate);
  }

  // Garde-fou anti-blocage près de la ligne d'arrivée (>= 95%, hors abandon/DNF) :
  // prolonge l'inertie de glisse avec décélération exponentielle tant que l'API n'a pas confirmé,
  // sans jamais dépasser targetRaceDistance avant le signal officiel.
  final isNearFinishCoast = !isBot &&
      status != 'abandoned' &&
      targetRaceDistance > 0 &&
      targetPacketDist >= targetRaceDistance * 0.95 &&
      targetPacketDist < targetRaceDistance;

  final launchBoost = computeLaunchBoostFactor(
    currentDisplayDist: currentDisplayDist,
    targetSpeedMs: desiredSpeedMs,
    isRaceActive: isRaceActive,
    status: status,
  );

  // Projection cinématique bornée (dead-reckoning) depuis l'état serveur.
  // Alignée au tick serveur (~1.0s) pour éviter les micro-blocages à 1Hz tout en bornant
  // l'écart entre clients à latences différentes (< 5m).
  // Au départ (< 18 m), autorise une projection plus réactive (jusqu'à 1.45s) pour
  // décoller franchement de la ligne de départ dès le premier paquet de puissance.
  final maxProjectionSec = isBot
      ? 2.0
      : (isNearFinishCoast ? 6.0 : (launchBoost > 0.0 ? 0.95 + 0.50 * launchBoost : 0.95));
  final projectedElapsedSec = math.min(maxProjectionSec, math.max(0.0, timeSincePacketSec));
  final double projectedAdvanceM;
  if (isNearFinishCoast && projectedElapsedSec > coastHoldSec) {
    final decayElapsedSec = projectedElapsedSec - coastHoldSec;
    projectedAdvanceM = baseSpeedMs * coastHoldSec +
        (baseSpeedMs / coastDecayRate) * (1.0 - math.exp(-decayElapsedSec * coastDecayRate));
  } else {
    projectedAdvanceM = desiredSpeedMs * projectedElapsedSec;
  }
  final projectedTargetDist = targetRaceDistance > 0
      ? math.min(targetRaceDistance, targetPacketDist + projectedAdvanceM)
      : targetPacketDist + projectedAdvanceM;

  final diff = targetPacketDist - currentDisplayDist;
  final trackingErrorM = projectedTargetDist - currentDisplayDist;
  final maxLeadOverProjectedM = math.max(
    0.8 + 0.6 * launchBoost,
    desiredSpeedMs * (0.35 + 0.15 * launchBoost),
  );
  double effectiveTargetSpeedMs = desiredSpeedMs;

  if (launchBoost > 0.0 && trackingErrorM > -0.4) {
    // Effet boost de démarrage : surcroît de poussée douce au décollage qui s'efface à 18 m
    effectiveTargetSpeedMs *= (1.0 + 0.30 * launchBoost);
  }

  if (trackingErrorM > 0) {
    if (effectiveTargetSpeedMs > 0 && (isNearFinishCoast || timeSincePacketSec <= coastHoldSec)) {
      final catchupGain = launchBoost > 0.0 ? 1.8 : 1.6;
      final catchupBoost =
          math.min(effectiveTargetSpeedMs * 0.85 + 2.5, trackingErrorM * catchupGain);
      effectiveTargetSpeedMs += catchupBoost;
    } else if (diff > 0) {
      effectiveTargetSpeedMs = math.max(0.35, math.min(8.0, diff * 2.2));
    }
  } else if (trackingErrorM < 0) {
    final leadM = -trackingErrorM;
    if (leadM >= maxLeadOverProjectedM) {
      effectiveTargetSpeedMs = math.max(0.0, desiredSpeedMs * 0.15);
    } else {
      final leadRatio = leadM / maxLeadOverProjectedM;
      effectiveTargetSpeedMs *= math.max(0.15, 1.0 - leadRatio * 0.85);
    }
  }

  if (launchBoost > 0.0) {
    effectiveTargetSpeedMs = math.min(8.33, effectiveTargetSpeedMs);
  }

  // Inertie hydrodynamique sur la vitesse (filtre passe-bas continu).
  // Réponse nettement plus nerveuse au démarrage (rate jusqu'à 16.0) pour décoller vite du 0 m.
  final safeSpeed = currentSpeedMs.isFinite ? currentSpeedMs : effectiveTargetSpeedMs;
  final accelRate = launchBoost > 0.0 ? (6.5 + 9.5 * launchBoost) : 6.5;
  final speedResponseRate = effectiveTargetSpeedMs >= safeSpeed ? accelRate : 5.5;
  final nextSpeed = math.max(0.0, smoothExp(safeSpeed, effectiveTargetSpeedMs, dt, speedResponseRate));

  double nextDist = currentDisplayDist + nextSpeed * dt;

  // Réconciliation bidirectionnelle douce : si l'affichage a dépassé la cible projetée
  // (ex: dérive ou paquet serveur corrigé), converger progressivement sans téléportation.
  // Hors phase de glisse finale où le kayak ne doit jamais reculer sur sa propre inertie.
  if (!isNearFinishCoast && trackingErrorM < -0.25) {
    final overshootM = -trackingErrorM;
    final correctionRate = overshootM > 4.0 ? 4.5 : 2.2;
    final pullBack = math.min(overshootM, overshootM * (1.0 - math.exp(-correctionRate * dt)));
    nextDist = math.max(projectedTargetDist, nextDist - pullBack);
  }

  if (diff.abs() <= 0.02 && desiredSpeedMs <= 0.05) {
    nextDist = targetPacketDist;
  }

  if (targetRaceDistance > 0 && targetPacketDist < targetRaceDistance) {
    final preFinishCap = math.max(targetPacketDist, targetRaceDistance - 0.2);
    nextDist = math.min(nextDist, preFinishCap);
  }

  if (targetRaceDistance > 0 && nextDist > targetRaceDistance) {
    nextDist = targetRaceDistance;
  }

  return (displayDist: nextDist, currentSpeedMs: nextSpeed);
}
