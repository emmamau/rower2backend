import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../models/race_session_state.dart';

/// Retourne true si le décompte centré discret Phase 1 (15s -> 4s) doit être affiché.
///
/// - Valable pour tous les salons et courses à décompte (duel 1v1, multijoueur,
///   course publique, salon permanent administrateur), participant ou spectateur.
/// - Strictement borné à 15..4s : à partir de 3s, la Phase 2 (3, 2, 1, GO!) prend le relais.
/// - Jamais affiché pour les modes solo et duel contre bot (départ au 1er coup de rame).
bool shouldShowCenteredPreStartCountdown(
  RaceSessionState state, {
  bool showPodiumModal = false,
}) {
  if (showPodiumModal) return false;
  if (state.isFalseStartWarningActive || state.isFalseStartPenaltyLocked) {
    return false;
  }
  if (state.isFirstStrokeMode) return false;
  return state.phase == RacePhase.countdown15s &&
      state.countdownSeconds >= 4 &&
      state.countdownSeconds <= 15;
}

/// Retourne true si le décompte final Phase 2 (3, 2, 1, GO!) doit être affiché.
bool shouldShowThreeSecFinalCountdown(
  RaceSessionState state, {
  bool showPodiumModal = false,
  bool showGoFlash = false,
}) {
  if (showPodiumModal) return false;
  if (state.isFalseStartWarningActive || state.isFalseStartPenaltyLocked) {
    return false;
  }
  if (state.isFirstStrokeMode && !showGoFlash) return false;
  return (state.phase == RacePhase.countdown15s &&
          state.countdownSeconds >= 1 &&
          state.countdownSeconds <= 3) ||
      showGoFlash;
}

/// Décompte centré discret Phase 1 (15s -> 4s), aligné visuellement avec le front web Angular.
///
/// Non-bloquant ([IgnorePointer]) et translucide afin de préserver la lisibilité
/// complète des kayaks alignés dans leurs lignes d'eau en mode portrait comme paysage.
class PreStartCountdownOverlay extends StatelessWidget {
  final int seconds;
  final String title;
  final String subtitle;

  const PreStartCountdownOverlay({
    super.key,
    required this.seconds,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isCompactLandscape = size.height < 430;
    final isWide = size.width >= 700 && !isCompactLandscape;

    final numberFontSize = isCompactLandscape ? 58.0 : (isWide ? 92.0 : 76.0);
    final titleFontSize = isCompactLandscape ? 11.0 : (isWide ? 14.0 : 12.5);
    final subFontSize = isCompactLandscape ? 11.0 : (isWide ? 14.0 : 12.5);
    final verticalGap = isCompactLandscape ? 4.0 : 8.0;

    return IgnorePointer(
      child: Semantics(
        label: '$title ${seconds}s',
        child: SizedBox.expand(
          key: const Key('centered_prestart_countdown_15_4'),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.center,
                radius: 0.62,
                colors: [
                  Color(0x3D060D1D),
                  Color(0x0F060D1D),
                  Colors.transparent,
                ],
                stops: [0.0, 0.45, 1.0],
              ),
            ),
            child: Center(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: isCompactLandscape ? 6 : 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isCompactLandscape ? 12 : 16,
                        vertical: isCompactLandscape ? 3 : 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x70060D1D),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: AppColors.cyan.withOpacity(0.35),
                          width: 1,
                        ),
                      ),
                      child: Text(
                        title.toUpperCase(),
                        style: TextStyle(
                          color: AppColors.yellow,
                          fontSize: titleFontSize,
                          fontWeight: FontWeight.w800,
                          letterSpacing: isCompactLandscape ? 2.0 : 2.6,
                          shadows: const [
                            Shadow(color: Colors.black87, blurRadius: 8),
                          ],
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    SizedBox(height: verticalGap),
                    TweenAnimationBuilder<double>(
                      key: ValueKey('prestart_tick_$seconds'),
                      tween: Tween<double>(
                        begin: disableAnimations ? 1.0 : 0.0,
                        end: 1.0,
                      ),
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      builder: (context, progress, child) {
                        final scale = 1.14 - (0.14 * progress);
                        final opacity = 0.58 + (0.42 * progress);
                        return Opacity(
                          opacity: opacity.clamp(0.0, 1.0),
                          child: Transform.scale(scale: scale, child: child),
                        );
                      },
                      child: Text(
                        '$seconds',
                        key: const Key('centered_prestart_countdown_number'),
                        style: TextStyle(
                          color: const Color(0xFFF8FAFC),
                          fontSize: numberFontSize,
                          fontWeight: FontWeight.w900,
                          height: 0.96,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          shadows: [
                            Shadow(
                              color: AppColors.cyan.withOpacity(0.62),
                              blurRadius: 20,
                            ),
                            Shadow(
                              color: AppColors.cyan.withOpacity(0.28),
                              blurRadius: 40,
                            ),
                            const Shadow(
                              color: Color(0xEB060D1D),
                              offset: Offset(0, 4),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: verticalGap),
                    Text(
                      subtitle.toUpperCase(),
                      style: TextStyle(
                        color: const Color(0xEBF1F5F9),
                        fontSize: subFontSize,
                        fontWeight: FontWeight.w800,
                        letterSpacing: isCompactLandscape ? 1.4 : 1.8,
                        shadows: const [
                          Shadow(
                            color: Color(0xEB060D1D),
                            offset: Offset(0, 2),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
