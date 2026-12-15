import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/race_camera.dart';

void main() {
  group('race_camera', () {
    test('computeFollowCameraTarget clamps between start offset and finish view', () {
      expect(computeFollowCameraTarget(0, 2000, 800), -kStartLineOffsetPx);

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

    test('resolveFollowedBoatKey locks onto myUserId case-insensitively when no manual follow', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['host_abc', 'guest_xyz'],
        followedUserId: null,
        myUserId: '  Host_ABC  ',
        fallbackLeaderKey: 'Guest_XYZ',
      );
      expect(key, 'host_abc');
    });

    test('resolveFollowedBoatKey respects valid manual follow case-insensitively', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['host_abc', 'guest_xyz'],
        followedUserId: 'Guest_XYZ',
        myUserId: 'host_abc',
        fallbackLeaderKey: 'host_abc',
      );
      expect(key, 'guest_xyz');
    });

    test('resolveFollowedBoatKey falls back to myUserId when manual follow disappears', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['host_abc', 'guest_new'],
        followedUserId: 'guest_old',
        myUserId: 'HOST_ABC',
        fallbackLeaderKey: 'guest_new',
      );
      expect(key, 'host_abc');
    });

    test('resolveFollowedBoatKey falls back to normalized leader key when myUserId is absent', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['alpha', 'guest_xyz'],
        followedUserId: null,
        myUserId: 'host_missing',
        fallbackLeaderKey: '  Guest_XYZ ',
      );
      expect(key, 'guest_xyz');
    });

    test('resolveFollowedBoatKey falls back to first available key if leader is also missing', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['alpha', 'beta'],
        followedUserId: 'gone',
        myUserId: 'host_missing',
        fallbackLeaderKey: 'leader_missing',
      );
      expect(key, 'alpha');
    });

    test('resolveFollowedBoatKey returns empty string when map is empty', () {
      final key = resolveFollowedBoatKey(
        availableKeys: const [],
        followedUserId: 'guest_xyz',
        myUserId: 'host_abc',
      );
      expect(key, '');
    });
  });
}
