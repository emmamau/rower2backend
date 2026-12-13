import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../private_rooms/models/coach_models.dart';

class CoachWaterHud extends ConsumerStatefulWidget {
  final CoachLiveState coachState;
  final RowingMetrics myMetrics;

  const CoachWaterHud({
    super.key,
    required this.coachState,
    required this.myMetrics,
  });

  @override
  ConsumerState<CoachWaterHud> createState() => _CoachWaterHudState();
}

class _CoachWaterHudState extends ConsumerState<CoachWaterHud> {
  int? _lastStepIndex;

  @override
  void didUpdateWidget(covariant CoachWaterHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    final idx = widget.coachState.stepIndex;
    if (widget.coachState.mode == 'plan' && _lastStepIndex != null && idx != _lastStepIndex) {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.mediumImpact();
    }
    _lastStepIndex = idx;
  }

  String _phaseTitle(I18nNotifier i18n) {
    final s = widget.coachState;
    if (s.mode == 'ghost') {
      return i18n.t('race_coach_ghost_duel');
    }
    switch (s.phaseType) {
      case 'warmup':
        return i18n.t('race_coach_warmup');
      case 'work':
        return i18n.t('race_coach_work_rep', {'rep': s.repIndex, 'total': s.repTotal});
      case 'rest':
        return i18n.t('race_coach_rest_rep', {'rep': s.repIndex, 'total': s.repTotal});
      case 'cooldown':
        return i18n.t('race_coach_cooldown');
      case 'finished':
        return i18n.t('race_coach_finished');
      default:
        return i18n.t('race_coach_default_title');
    }
  }

  String _remainingLabel(I18nNotifier i18n) {
    final s = widget.coachState;
    if (s.mode != 'plan' || s.phaseType == 'finished') return '';
    if (s.criterion == 'strokes') {
      return i18n.t('race_coach_strokes_count', {'count': s.remainingValue});
    }
    final sec = s.remainingValue.clamp(0, 86400);
    final m = sec ~/ 60;
    final rem = sec % 60;
    return '$m:${rem.toString().padLeft(2, '0')}';
  }

  String _targetsSummary() {
    final s = widget.coachState;
    final parts = <String>[];
    if (s.targetPowerW != null && s.targetPowerW! > 0) parts.add('${s.targetPowerW} W');
    if (s.targetSpm != null && s.targetSpm! > 0) parts.add('${s.targetSpm} spm');
    if (s.targetHrBpm != null && s.targetHrBpm! > 0) parts.add('${s.targetHrBpm} bpm');
    if (s.targetPaceSec != null && s.targetPaceSec! > 0) {
      final m = s.targetPaceSec! ~/ 60;
      final sec = s.targetPaceSec! % 60;
      parts.add('$m:${sec.toString().padLeft(2, '0')}/500m');
    }
    return parts.join(' · ');
  }

  ({Color bg, Color fg, String label})? _zoneFeedback(I18nNotifier i18n) {
    final s = widget.coachState;
    final m = widget.myMetrics;
    if (s.phaseType == 'finished') return null;

    if (s.targetPowerW != null && s.targetPowerW! > 0 && m.instantPower > 0) {
      if (m.instantPower < s.targetPowerW! * 0.9) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: i18n.t('race_coach_zone_push'));
      }
      if (m.instantPower > s.targetPowerW! * 1.1) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: i18n.t('race_coach_zone_ease'));
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: i18n.t('race_coach_zone_in_zone'));
    }

    if (s.targetSpm != null && s.targetSpm! > 0 && m.strokeRate > 0) {
      if (m.strokeRate < s.targetSpm! - 2) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: i18n.t('race_coach_zone_push'));
      }
      if (m.strokeRate > s.targetSpm! + 2) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: i18n.t('race_coach_zone_ease'));
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: i18n.t('race_coach_zone_in_zone'));
    }

    if (s.targetHrBpm != null && s.targetHrBpm! > 0 && m.heartRate > 0) {
      if (m.heartRate < s.targetHrBpm! - 6) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: i18n.t('race_coach_zone_raise_hr'));
      }
      if (m.heartRate > s.targetHrBpm! + 6) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: i18n.t('race_coach_zone_lower_hr'));
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: i18n.t('race_coach_zone_in_zone'));
    }

    if (s.targetPaceSec != null && s.targetPaceSec! > 0 && m.instantPace > 0) {
      if (m.instantPace > s.targetPaceSec! + 4) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: i18n.t('race_coach_zone_push'));
      }
      if (m.instantPace < s.targetPaceSec! - 4) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: i18n.t('race_coach_zone_ease'));
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: i18n.t('race_coach_zone_in_zone'));
    }

    return null;
  }

  String _nextPhaseLabel(I18nNotifier i18n) {
    final n = widget.coachState.nextPhase;
    if (n == null) return '';
    final name = n.phaseType == 'work'
        ? i18n.t('race_coach_next_work', {'rep': n.repIndex, 'total': n.repTotal})
        : n.phaseType == 'rest'
            ? i18n.t('race_coach_next_rest')
            : n.phaseType == 'cooldown'
                ? i18n.t('race_coach_next_cooldown')
                : i18n.t('race_coach_next_finish');
    final val = n.criterion == 'strokes'
        ? i18n.t('race_coach_strokes_count', {'count': n.targetValue})
        : (n.targetValue >= 60
            ? '${n.targetValue ~/ 60}m${n.targetValue % 60 > 0 ? '${n.targetValue % 60}s' : ''}'
            : '${n.targetValue}s');
    return i18n.t('race_coach_next_phase', {'name': name, 'val': val});
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final remaining = _remainingLabel(i18n);
    final targets = _targetsSummary();
    final zone = _zoneFeedback(i18n);
    final nextLbl = _nextPhaseLabel(i18n);

    return Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xDF0B1426),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF00D4FF).withOpacity(0.5)),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.45), blurRadius: 14, offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.drag_indicator, size: 16, color: Colors.white54),
                  const SizedBox(width: 4),
                  Text(
                    _phaseTitle(i18n),
                    style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ],
              ),
              if (remaining.isNotEmpty)
                Text(
                  remaining,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15),
                ),
            ],
          ),
            if (targets.isNotEmpty || zone != null) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      targets,
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (zone != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: zone.bg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        zone.label,
                        style: TextStyle(color: zone.fg, fontWeight: FontWeight.w700, fontSize: 11),
                      ),
                    ),
                ],
              ),
            ],
          if (nextLbl.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              nextLbl,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}
