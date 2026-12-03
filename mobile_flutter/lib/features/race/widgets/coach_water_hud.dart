import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ble/models/rowing_metrics.dart';
import '../../private_rooms/models/coach_models.dart';

class CoachWaterHud extends StatefulWidget {
  final CoachLiveState coachState;
  final RowingMetrics myMetrics;
  final bool isFr;

  const CoachWaterHud({
    super.key,
    required this.coachState,
    required this.myMetrics,
    this.isFr = true,
  });

  @override
  State<CoachWaterHud> createState() => _CoachWaterHudState();
}

class _CoachWaterHudState extends State<CoachWaterHud> {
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

  String _phaseTitle(bool isFr) {
    final s = widget.coachState;
    if (s.mode == 'ghost') {
      return isFr ? '👻 Duel Fantôme (PR)' : '👻 Ghost Duel (PR)';
    }
    switch (s.phaseType) {
      case 'warmup':
        return isFr ? '🔥 Échauffement' : '🔥 Warmup';
      case 'work':
        return isFr ? '⚡ Effort ${s.repIndex}/${s.repTotal}' : '⚡ Work ${s.repIndex}/${s.repTotal}';
      case 'rest':
        return isFr ? '😮‍💨 Repos ${s.repIndex}/${s.repTotal}' : '😮‍💨 Rest ${s.repIndex}/${s.repTotal}';
      case 'cooldown':
        return isFr ? '🧘 Récupération' : '🧘 Cooldown';
      case 'finished':
        return isFr ? '🏁 Séance terminée' : '🏁 Session Complete';
      default:
        return '🎓 Coach';
    }
  }

  String _remainingLabel(bool isFr) {
    final s = widget.coachState;
    if (s.mode != 'plan' || s.phaseType == 'finished') return '';
    if (s.criterion == 'strokes') {
      return isFr ? '${s.remainingValue} coups' : '${s.remainingValue} strokes';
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

  ({Color bg, Color fg, String label})? _zoneFeedback(bool isFr) {
    final s = widget.coachState;
    final m = widget.myMetrics;
    if (s.phaseType == 'finished') return null;

    if (s.targetPowerW != null && s.targetPowerW! > 0 && m.instantPower > 0) {
      if (m.instantPower < s.targetPowerW! * 0.9) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: isFr ? '▲ Accélérer' : '▲ Push');
      }
      if (m.instantPower > s.targetPowerW! * 1.1) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: isFr ? '▼ Ralentir' : '▼ Ease');
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: isFr ? '✓ Dans la zone' : '✓ In zone');
    }

    if (s.targetSpm != null && s.targetSpm! > 0 && m.strokeRate > 0) {
      if (m.strokeRate < s.targetSpm! - 2) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: isFr ? '▲ Accélérer' : '▲ Push');
      }
      if (m.strokeRate > s.targetSpm! + 2) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: isFr ? '▼ Ralentir' : '▼ Ease');
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: isFr ? '✓ Dans la zone' : '✓ In zone');
    }

    if (s.targetHrBpm != null && s.targetHrBpm! > 0 && m.heartRate > 0) {
      if (m.heartRate < s.targetHrBpm! - 6) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: isFr ? '▲ Monter cardio' : '▲ Raise HR');
      }
      if (m.heartRate > s.targetHrBpm! + 6) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: isFr ? '▼ Baisser cardio' : '▼ Lower HR');
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: isFr ? '✓ Dans la zone' : '✓ In zone');
    }

    if (s.targetPaceSec != null && s.targetPaceSec! > 0 && m.instantPace > 0) {
      if (m.instantPace > s.targetPaceSec! + 4) {
        return (bg: Colors.amber.withOpacity(0.25), fg: Colors.amberAccent, label: isFr ? '▲ Accélérer' : '▲ Push');
      }
      if (m.instantPace < s.targetPaceSec! - 4) {
        return (bg: Colors.red.withOpacity(0.25), fg: Colors.redAccent, label: isFr ? '▼ Ralentir' : '▼ Ease');
      }
      return (bg: Colors.green.withOpacity(0.25), fg: Colors.greenAccent, label: isFr ? '✓ Dans la zone' : '✓ In zone');
    }

    return null;
  }

  String _nextPhaseLabel(bool isFr) {
    final n = widget.coachState.nextPhase;
    if (n == null) return '';
    final name = n.phaseType == 'work'
        ? (isFr ? 'Effort ${n.repIndex}/${n.repTotal}' : 'Work ${n.repIndex}/${n.repTotal}')
        : n.phaseType == 'rest'
            ? (isFr ? 'Repos' : 'Rest')
            : n.phaseType == 'cooldown'
                ? (isFr ? 'Récupération' : 'Cooldown')
                : (isFr ? 'Fin' : 'Finish');
    final val = n.criterion == 'strokes'
        ? (isFr ? '${n.targetValue} coups' : '${n.targetValue} strokes')
        : (n.targetValue >= 60
            ? '${n.targetValue ~/ 60}m${n.targetValue % 60 > 0 ? '${n.targetValue % 60}s' : ''}'
            : '${n.targetValue}s');
    return isFr ? 'Suivant : $name ($val)' : 'Next: $name ($val)';
  }

  @override
  Widget build(BuildContext context) {
    final isFr = widget.isFr;
    final remaining = _remainingLabel(isFr);
    final targets = _targetsSummary();
    final zone = _zoneFeedback(isFr);
    final nextLbl = _nextPhaseLabel(isFr);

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
                    _phaseTitle(isFr),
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
