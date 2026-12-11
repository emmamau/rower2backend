import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/models/metric_trend_tracker.dart';

void main() {
  group('classifyEffortZone', () {
    test('maps watts to expected intensity zones', () {
      expect(classifyEffortZone(0), EffortZone.rest);
      expect(classifyEffortZone(90), EffortZone.z1Recovery);
      expect(classifyEffortZone(140), EffortZone.z2Endurance);
      expect(classifyEffortZone(200), EffortZone.z3Tempo);
      expect(classifyEffortZone(260), EffortZone.z4Threshold);
      expect(classifyEffortZone(350), EffortZone.z5Sprint);
    });
  });

  group('computeMetricTrend', () {
    test('detects upward, downward, and stable trends with inversion for pace', () {
      expect(computeMetricTrend(220, 200, threshold: 8), MetricTrend.up);
      expect(computeMetricTrend(180, 200, threshold: 8), MetricTrend.down);
      expect(computeMetricTrend(203, 200, threshold: 8), MetricTrend.stable);

      // Pace: lower seconds/500m means faster (upward performance)
      expect(computeMetricTrend(110, 118, threshold: 2, invert: true), MetricTrend.up);
      expect(computeMetricTrend(125, 118, threshold: 2, invert: true), MetricTrend.down);
    });
  });

  group('MetricTrendTracker', () {
    test('evaluates sliding window samples accurately', () {
      final tracker = MetricTrendTracker(window: const Duration(seconds: 4));
      tracker.addSample(watts: 150, spm: 22, paceSec: 130, timestampMs: 1000);
      tracker.addSample(watts: 155, spm: 22, paceSec: 129, timestampMs: 2000);
      tracker.addSample(watts: 195, spm: 26, paceSec: 120, timestampMs: 3000);

      final eval = tracker.evaluate(
        currentWatts: 200,
        currentSpm: 27,
        currentPaceSec: 118,
      );

      expect(eval.wattsTrend, MetricTrend.up);
      expect(eval.spmTrend, MetricTrend.up);
      expect(eval.paceTrend, MetricTrend.up);
      expect(eval.zone, EffortZone.z3Tempo);
    });
  });
}
