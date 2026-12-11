import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/stroke_animation_controller.dart';

void main() {
  group('StrokeAnimationController', () {
    test('déclenche immédiatement le driveSurge et alterne de côté sur incrément de strokeCount', () {
      const initial = StrokeCycleState(
        progress: 0.72,
        sideIndex: 0,
        strokePhaseRad: 2.9,
        driveSurge: 0.05,
        stage: StrokePhaseStage.recovery,
        lastStrokeCount: 4,
      );

      final next = stepStrokeCycle(
        current: initial,
        spm: 28.0,
        watts: 220,
        isActive: true,
        dt: 0.016,
        strokeCount: 5,
      );

      expect(next.sideIndex, 1);
      expect(next.lastStrokeCount, 5);
      expect(next.driveSurge, greaterThanOrEqualTo(0.45));
      expect(next.stage, StrokePhaseStage.catchPhase);
      expect(next.strokePhaseRad, greaterThanOrEqualTo(math.pi));
    });

    test('modélise les 4 phases avec un drive plus rapide que le recovery', () {
      var state = const StrokeCycleState(progress: 0.0, sideIndex: 0);
      final stagesSeen = <StrokePhaseStage>{};
      double driveAngleDelta = 0.0;
      double recoveryAngleDelta = 0.0;

      // 30 SPM => 1 coup = 2.0s => 125 steps de 0.016s
      for (int i = 0; i < 125; i++) {
        final prevAngle = state.strokePhaseRad;
        final prevSide = state.sideIndex;
        state = stepStrokeCycle(
          current: state,
          spm: 30.0,
          watts: 200,
          isActive: true,
          dt: 0.016,
        );
        stagesSeen.add(state.stage);
        if (state.sideIndex == prevSide) {
          final delta = (state.strokePhaseRad - prevAngle).abs();
          if (state.stage == StrokePhaseStage.drive) {
            driveAngleDelta += delta;
          } else if (state.stage == StrokePhaseStage.recovery) {
            recoveryAngleDelta += delta;
          }
        }
      }

      expect(
        stagesSeen,
        containsAll([
          StrokePhaseStage.catchPhase,
          StrokePhaseStage.drive,
          StrokePhaseStage.finish,
          StrokePhaseStage.recovery,
        ]),
      );
      expect(driveAngleDelta, greaterThan(recoveryAngleDelta));
    });

    test('amortit proprement le driveSurge lorsque le rameur est inactif', () {
      var state = const StrokeCycleState(
        progress: 0.25,
        sideIndex: 0,
        driveSurge: 0.9,
        stage: StrokePhaseStage.drive,
      );

      for (int i = 0; i < 40; i++) {
        state = stepStrokeCycle(
          current: state,
          spm: 0.0,
          watts: 0,
          isActive: false,
          dt: 0.03,
        );
      }

      expect(state.stage, StrokePhaseStage.idle);
      expect(state.driveSurge, lessThan(0.05));
    });
  });
}
