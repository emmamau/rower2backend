import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../controllers/race_controller.dart';
import '../models/race_session_state.dart';

/// Gère le masquage automatique des contrôles du Mode Test après inactivité
/// afin de permettre des captures d'écran propres pendant la course, tout en
/// les réaffichant immédiatement dès que l'utilisateur touche l'écran.
final virtualControlsVisibilityProvider =
    StateNotifierProvider.autoDispose<VirtualControlsVisibilityNotifier, bool>(
  (ref) => VirtualControlsVisibilityNotifier(),
);

class VirtualControlsVisibilityNotifier extends StateNotifier<bool> {
  final Duration inactivityTimeout;
  Timer? _hideTimer;

  VirtualControlsVisibilityNotifier({
    this.inactivityTimeout = const Duration(seconds: 4),
  }) : super(true);

  void _startHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(inactivityTimeout, () {
      if (mounted) state = false;
    });
  }

  void onUserInteraction({required bool shouldAutoHide}) {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!state) state = true;
    if (shouldAutoHide) {
      _startHideTimer();
    }
  }

  void syncAutoHideState(bool shouldAutoHide) {
    if (!shouldAutoHide) {
      _hideTimer?.cancel();
      _hideTimer = null;
      if (!state) state = true;
      return;
    }
    if (_hideTimer == null && state) {
      _startHideTimer();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }
}

class _AutoHideVirtualControls extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _AutoHideVirtualControls({
    required this.visible,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedCrossFade(
        firstChild: child,
        secondChild: const SizedBox.shrink(),
        crossFadeState:
            visible ? CrossFadeState.showFirst : CrossFadeState.showSecond,
        duration: const Duration(milliseconds: 240),
        sizeCurve: Curves.easeInOut,
        firstCurve: Curves.easeOut,
        secondCurve: Curves.easeIn,
      ),
    );
  }
}

/// Panneau de contrôle tactile affiché pendant la course lorsque le Rameur Virtuel (Mode Test) est actif.
/// Permet au testeur de simuler des coups de rame manuels ou d'activer l'auto-rame à différentes allures.
class VirtualRowerControlBar extends ConsumerWidget {
  const VirtualRowerControlBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final bleService = ref.watch(bleFtmsServiceProvider);
    final isRaceEndedOrPaused = ref.watch(
      raceControllerProvider.select(
        (s) =>
            s.phase == RacePhase.finished ||
            s.phase == RacePhase.abandoned ||
            (s.phase == RacePhase.solo &&
                s.offlineStatus == OfflineSessionStatus.paused),
      ),
    );
    if (!bleService.isVirtualRower || isRaceEndedOrPaused) {
      return const SizedBox.shrink();
    }
    final isAutoVisible = ref.watch(virtualControlsVisibilityProvider);

    return _AutoHideVirtualControls(
      visible: isAutoVisible,
      child: StreamBuilder<AutoRowPace?>(
      stream: bleService.autoRowPaceStream,
      initialData: bleService.autoRowPace,
      builder: (context, snap) {
        final activePace = snap.data;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0B1726),
            border: const Border(
              top: BorderSide(color: Color(0xFF10B981), width: 1.5),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withOpacity(0.2),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF34D399).withOpacity(0.5)),
                      ),
                      child: Text(
                        i18n.t('virtual_mode_test'),
                        style: const TextStyle(
                          color: Color(0xFF34D399),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      i18n.t('virtual_auto_row_label'),
                      style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _PaceChip(
                              label: i18n.t('virtual_off'),
                              selected: activePace == null,
                              onTap: () => bleService.setVirtualAutoRowPace(null),
                            ),
                            const SizedBox(width: 6),
                            for (final pace in AutoRowPace.values) ...[
                              _PaceChip(
                                label: '${i18n.t(pace.i18nKey)} (${pace.spm})',
                                selected: activePace == pace,
                                onTap: () => bleService.setVirtualAutoRowPace(
                                  activePace == pace ? null : pace,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 2,
                    ),
                    icon: const Icon(Icons.rowing, size: 22),
                    label: Text(
                      i18n.t('virtual_stroke_btn'),
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 0.5),
                    ),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      bleService.triggerVirtualStroke();
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
    );
  }
}

/// Contrôles flottants semi-transparents du Mode Test (Rameur Virtuel) en sur-impression sur la vue 3D.
/// Ne déforme pas le canvas 3D : pilule compacte pour cycler l'Auto-rame + bouton « COUP DE RAME ».
class VirtualRower3DOverlay extends ConsumerWidget {
  const VirtualRower3DOverlay({super.key});

  AutoRowPace? _nextPace(AutoRowPace? current) {
    const paces = AutoRowPace.values;
    if (current == null) return paces.first;
    final idx = paces.indexOf(current);
    if (idx < 0 || idx >= paces.length - 1) return null;
    return paces[idx + 1];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final bleService = ref.watch(bleFtmsServiceProvider);
    final isRaceEndedOrPaused = ref.watch(
      raceControllerProvider.select(
        (s) =>
            s.phase == RacePhase.finished ||
            s.phase == RacePhase.abandoned ||
            (s.phase == RacePhase.solo &&
                s.offlineStatus == OfflineSessionStatus.paused),
      ),
    );
    if (!bleService.isVirtualRower || isRaceEndedOrPaused) {
      return const SizedBox.shrink();
    }
    final isAutoVisible = ref.watch(virtualControlsVisibilityProvider);

    return _AutoHideVirtualControls(
      visible: isAutoVisible,
      child: StreamBuilder<AutoRowPace?>(
      stream: bleService.autoRowPaceStream,
      initialData: bleService.autoRowPace,
      builder: (context, snap) {
        final activePace = snap.data;
        final isAutoOn = activePace != null;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  bleService.setVirtualAutoRowPace(_nextPace(activePace));
                },
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                  decoration: BoxDecoration(
                    color: isAutoOn
                        ? const Color(0xFF10B981).withOpacity(0.28)
                        : const Color(0xFF060D1D).withOpacity(0.68),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isAutoOn ? const Color(0xFF34D399) : Colors.white24,
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isAutoOn ? Icons.autorenew : Icons.play_disabled,
                        size: 15,
                        color: isAutoOn ? const Color(0xFF34D399) : Colors.white70,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        isAutoOn
                            ? '${i18n.t('virtual_auto_short')} : ${i18n.t(activePace.i18nKey)} (${activePace.spm})'
                            : '${i18n.t('virtual_auto_short')} : ${i18n.t('virtual_off')}',
                        style: TextStyle(
                          color: isAutoOn ? const Color(0xFF34D399) : Colors.white70,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  HapticFeedback.lightImpact();
                  bleService.triggerVirtualStroke();
                },
                borderRadius: BorderRadius.circular(22),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withOpacity(0.78),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: const Color(0xFF6EE7B7),
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF10B981).withOpacity(0.35),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.rowing, size: 18, color: Colors.black),
                      const SizedBox(width: 6),
                      Text(
                        i18n.t('virtual_stroke_btn'),
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
    );
  }
}

class _PaceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PaceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF10B981).withOpacity(0.28) : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? const Color(0xFF34D399) : Colors.white24,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF34D399) : Colors.white70,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
