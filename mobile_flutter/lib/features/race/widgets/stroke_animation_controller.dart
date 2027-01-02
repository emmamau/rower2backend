import 'dart:math' as math;

/// Phases biomécaniques d'un coup de pagaie en kayak.
enum StrokePhaseStage {
  idle,
  catchPhase, // Attaque : entrée franche de la pale dans l'eau
  drive, // Propulsion : tirage rapide générant la poussée
  finish, // Sortie : extraction de la pale
  recovery, // Replacement : retour fluide vers l'attaque opposée
}

/// État d'animation du cycle de coup de rame pour un kayak.
class StrokeCycleState {
  /// Progression normalisée dans le coup courant [0.0, 1.0).
  final double progress;

  /// Côté actif de la pagaie : 0 = droite (0..π), 1 = gauche (π..2π).
  final int sideIndex;

  /// Angle continu transmis au moteur de rendu 3D (radians, 0..2π).
  final double strokePhaseRad;

  /// Intensité instantanée de poussée/propulsion [0.0, 1.0] (pic au drive).
  final double driveSurge;

  /// Phase biomécanique courante.
  final StrokePhaseStage stage;

  /// Dernier compteur de coups observé (pour synchronisation sur événement réel).
  final int lastStrokeCount;

  /// Dernière force instantanée observée (pour détection d'attaque SmartRow).
  final double lastForce;

  const StrokeCycleState({
    this.progress = 0.0,
    this.sideIndex = 0,
    this.strokePhaseRad = 0.0,
    this.driveSurge = 0.0,
    this.stage = StrokePhaseStage.idle,
    this.lastStrokeCount = 0,
    this.lastForce = 0.0,
  });

  StrokeCycleState copyWith({
    double? progress,
    int? sideIndex,
    double? strokePhaseRad,
    double? driveSurge,
    StrokePhaseStage? stage,
    int? lastStrokeCount,
    double? lastForce,
  }) {
    return StrokeCycleState(
      progress: progress ?? this.progress,
      sideIndex: sideIndex ?? this.sideIndex,
      strokePhaseRad: strokePhaseRad ?? this.strokePhaseRad,
      driveSurge: driveSurge ?? this.driveSurge,
      stage: stage ?? this.stage,
      lastStrokeCount: lastStrokeCount ?? this.lastStrokeCount,
      lastForce: lastForce ?? this.lastForce,
    );
  }
}

/// Avance d'un pas de simulation [dt] secondes pour le cycle de coup de rame.
///
/// - Modélise un cycle asymétrique réaliste :
///   - Attaque (0.00..0.10)
///   - Propulsion / Drive (0.10..0.42) -> balayage rapide + pic de `driveSurge`
///   - Sortie / Finish (0.42..0.52)
///   - Replacement / Recovery (0.52..1.00) -> retour fluide, amortissement du surge
/// - Si [strokeCount] augmente (événement réel FTMS/virtuel) ou si une attaque de
///   force est détectée, déclenche immédiatement le début du coup sur le côté opposé.
StrokeCycleState stepStrokeCycle({
  required StrokeCycleState current,
  required double spm,
  required int watts,
  required bool isActive,
  required double dt,
  int? strokeCount,
  double instantForce = 0.0,
}) {
  if (!isActive || (spm <= 1.0 && watts <= 0 && (strokeCount == null || strokeCount <= current.lastStrokeCount))) {
    final decayedSurge = (current.driveSurge * math.exp(-6.0 * dt)).clamp(0.0, 1.0);
    return current.copyWith(
      driveSurge: decayedSurge < 0.01 ? 0.0 : decayedSurge,
      stage: StrokePhaseStage.idle,
      lastForce: instantForce,
    );
  }

  final safeDt = dt.clamp(0.001, 0.05);
  double progress = current.progress;
  int sideIndex = current.sideIndex;
  double driveSurge = current.driveSurge;
  int nextStrokeCount = current.lastStrokeCount;

  bool triggeredByEvent = false;
  if (strokeCount != null) {
    if (strokeCount < current.lastStrokeCount) {
      nextStrokeCount = strokeCount;
    } else if (strokeCount > current.lastStrokeCount) {
      nextStrokeCount = strokeCount;
      triggeredByEvent = true;
    }
  }

  final bool forceCatch =
      instantForce > 55.0 && current.lastForce <= 25.0 && progress > 0.45;

  if (triggeredByEvent || forceCatch) {
    // Bascule vers l'attaque du coup suivant : si piloté par strokeCount réel,
    // la parité (strokeCount & 1) évite tout double-basculement si progress >= 1.0
    // vient juste de tourner avant l'arrivée du paquet.
    sideIndex = triggeredByEvent ? (nextStrokeCount & 1) : ((sideIndex + 1) & 1);
    progress = 0.04;
    driveSurge = 1.0;
  } else {
    final effectiveSpm = spm > 1.0 ? spm.clamp(8.0, 60.0) : 18.0;
    final cycleDurationSec = 60.0 / effectiveSpm;
    final prevProgress = progress;
    progress += safeDt / cycleDurationSec;
    if (progress >= 1.0) {
      progress -= progress.floorToDouble();
      sideIndex = (sideIndex + 1) & 1;
    }

    // Déclenche le surge automatiquement à l'entrée du drive en mode SPM pur (adversaires/bots)
    if (prevProgress < 0.10 && progress >= 0.10) {
      driveSurge = 1.0;
    }
  }

  final stage = _classifyStage(progress);
  final mappedHalfPhase = _mapProgressToHalfCycleRatio(progress);
  final strokePhaseRad = (sideIndex * math.pi) + (mappedHalfPhase * math.pi);

  // Enveloppe de propulsion : pic maintenu pendant le drive, décroissance douce au recovery
  if (stage == StrokePhaseStage.drive) {
    final driveU = ((progress - 0.10) / 0.32).clamp(0.0, 1.0);
    final targetSurge = math.sin(driveU * math.pi * 0.85).clamp(0.35, 1.0);
    driveSurge = math.max(driveSurge * math.exp(-2.2 * safeDt), targetSurge);
  } else if (stage == StrokePhaseStage.catchPhase) {
    driveSurge = math.max(driveSurge, 0.45);
  } else {
    driveSurge = (driveSurge * math.exp(-5.2 * safeDt)).clamp(0.0, 1.0);
    if (driveSurge < 0.01) driveSurge = 0.0;
  }

  return StrokeCycleState(
    progress: progress,
    sideIndex: sideIndex,
    strokePhaseRad: strokePhaseRad,
    driveSurge: driveSurge,
    stage: stage,
    lastStrokeCount: nextStrokeCount,
    lastForce: instantForce,
  );
}

StrokePhaseStage _classifyStage(double p) {
  if (p < 0.10) return StrokePhaseStage.catchPhase;
  if (p < 0.42) return StrokePhaseStage.drive;
  if (p < 0.52) return StrokePhaseStage.finish;
  return StrokePhaseStage.recovery;
}

/// Convertit la progression linéaire [0..1) en angle normalisé [0..1) sur π radians
/// avec accélération marquée pendant le drive (0.10..0.42) et retour ralenti au recovery.
double _mapProgressToHalfCycleRatio(double p) {
  if (p < 0.10) {
    // Attaque : 0.00 -> 0.14
    return (p / 0.10) * 0.14;
  }
  if (p < 0.42) {
    // Drive : 0.14 -> 0.84 (70% de la course angulaire en 32% du temps)
    final u = (p - 0.10) / 0.32;
    final eased = 0.5 - 0.5 * math.cos(u * math.pi);
    return 0.14 + eased * 0.70;
  }
  if (p < 0.52) {
    // Sortie : 0.84 -> 0.93
    final u = (p - 0.42) / 0.10;
    return 0.84 + u * 0.09;
  }
  // Replacement : 0.93 -> 1.00 (la pale est hors de l'eau et se replace)
  final u = (p - 0.52) / 0.48;
  return 0.93 + u * 0.07;
}
