import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/race_camera.dart';

void main() {
  group('race_camera', () {
    test('computeFollowCameraTarget clamps between start offset and finish view', () {
      expect(computeFollowCameraTarget(0, 2000, 400), -kStartLineOffsetPx);

      final mid = computeFollowCameraTarget(500, 2000, 400, pxPerMeter: 10);
      expect(mid, 500 * 10 - 400 * kFollowAnchorRatio);

      final end = computeFollowCameraTarget(2000, 2000, 400, pxPerMeter: 10);
      expect(end, 2000 * 10 - 400 * kFinishViewRatio);
    });

    test('buoyColorAt matches start/end red zones and alternating yellow/white', () {
      expect(buoyColorAt(50, 2000), BuoyColor.red);
      expect(buoyColorAt(100, 2000), BuoyColor.red);
      expect(buoyColorAt(125, 2000), BuoyColor.white);
      expect(buoyColorAt(150, 2000), BuoyColor.yellow);
      expect(buoyColorAt(1750, 2000), BuoyColor.red);
      expect(buoyColorAt(2000, 2000), BuoyColor.red);
    });

    test('computeOffscreenBadges splits left and right boats and sorts by proximity', () {
      const boats = [
        OffscreenCandidate(userId: 'me', name: 'Me', dist: 500),
        OffscreenCandidate(userId: 'a', name: 'Alpha', dist: 400),
        OffscreenCandidate(userId: 'b', name: 'Beta', dist: 450),
        OffscreenCandidate(userId: 'c', name: 'Gamma', dist: 600),
      ];
      final camX = computeFollowCameraTarget(500, 2000, 400, pxPerMeter: 10);
      final badges = computeOffscreenBadges(boats, 'me', 500, camX, 400, pxPerMeter: 10);

      expect(badges.left.map((e) => e.userId).toList(), ['b', 'a']);
      expect(badges.right.map((e) => e.userId).toList(), ['c']);
    });
  });
}
