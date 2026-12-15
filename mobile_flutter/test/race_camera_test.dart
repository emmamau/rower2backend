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
        availableKeys: ['guest_xyz', 'host_abc'],
        followedUserId: null,
        myUserId: '  Host_ABC  ',
        fallbackLeaderKey: 'Guest_XYZ',
        hasManualSelection: false,
      );
      expect(key, 'host_abc');
    });

    test('resolveFollowedBoatKey ignores followedUserId when hasManualSelection is false', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['host_abc', 'guest_xyz'],
        followedUserId: 'guest_xyz',
        myUserId: 'host_abc',
        fallbackLeaderKey: 'guest_xyz',
        hasManualSelection: false,
      );
      expect(key, 'host_abc');
    });

    test('resolveFollowedBoatKey respects valid manual follow case-insensitively', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['host_abc', 'guest_xyz'],
        followedUserId: 'Guest_XYZ',
        myUserId: 'host_abc',
        fallbackLeaderKey: 'host_abc',
        hasManualSelection: true,
      );
      expect(key, 'guest_xyz');
    });

    test('resolveFollowedBoatKey falls back to myUserId when manual follow disappears', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['host_abc', 'guest_new'],
        followedUserId: 'guest_old',
        myUserId: 'HOST_ABC',
        fallbackLeaderKey: 'guest_new',
        hasManualSelection: true,
      );
      expect(key, 'host_abc');
    });

    test('resolveFollowedBoatKey never locks onto opponent when myUserId is known but temporarily absent', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['alpha', 'guest_xyz'],
        followedUserId: null,
        myUserId: 'host_missing',
        fallbackLeaderKey: '  Guest_XYZ ',
        hasManualSelection: false,
      );
      expect(key, '');
    });

    test('resolveFollowedBoatKey allows leader fallback only in pure spectator mode (empty myUserId)', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['alpha', 'guest_xyz'],
        followedUserId: null,
        myUserId: '',
        fallbackLeaderKey: '  Guest_XYZ ',
        hasManualSelection: false,
      );
      expect(key, 'guest_xyz');
    });

    test('resolveFollowedBoatKey falls back to first available key in spectator mode if leader is missing', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['alpha', 'beta'],
        followedUserId: 'gone',
        myUserId: '',
        fallbackLeaderKey: 'leader_missing',
        hasManualSelection: true,
      );
      expect(key, 'alpha');
    });

    test('resolveFollowedBoatKey returns empty string when map is empty', () {
      final key = resolveFollowedBoatKey(
        availableKeys: const [],
        followedUserId: 'guest_xyz',
        myUserId: 'host_abc',
        hasManualSelection: true,
      );
      expect(key, '');
    });

    test('resolveFollowedBoatKey falls back to unique myAssignedLane on ID mismatch', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['server_org_alias', 'guest_xyz'],
        followedUserId: null,
        myUserId: 'local_org_id',
        myAssignedLane: 1,
        boatLanesByKey: const {
          'SERVER_ORG_ALIAS': 1,
          'guest_xyz': 2,
        },
        fallbackLeaderKey: 'guest_xyz',
        hasManualSelection: false,
      );
      expect(key, 'server_org_alias');
    });

    test('resolveFollowedBoatKey returns empty string when myAssignedLane is ambiguous', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['server_org_alias', 'guest_xyz'],
        followedUserId: null,
        myUserId: 'local_org_id',
        myAssignedLane: 1,
        boatLanesByKey: const {
          'server_org_alias': 1,
          'guest_xyz': 1,
        },
        fallbackLeaderKey: 'guest_xyz',
        hasManualSelection: false,
      );
      expect(key, '');
    });

    test('resolveFollowedBoatKey returns empty string when myAssignedLane is missing or invalid', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['server_org_alias', 'guest_xyz'],
        followedUserId: null,
        myUserId: 'local_org_id',
        myAssignedLane: 0,
        boatLanesByKey: const {
          'server_org_alias': 1,
          'guest_xyz': 2,
        },
        fallbackLeaderKey: 'guest_xyz',
        hasManualSelection: false,
      );
      expect(key, '');
    });

    test('resolveFollowedBoatKey manual selection still overrides myAssignedLane fallback', () {
      final key = resolveFollowedBoatKey(
        availableKeys: ['server_org_alias', 'guest_xyz'],
        followedUserId: 'guest_xyz',
        myUserId: 'local_org_id',
        myAssignedLane: 1,
        boatLanesByKey: const {
          'server_org_alias': 1,
          'guest_xyz': 2,
        },
        fallbackLeaderKey: 'server_org_alias',
        hasManualSelection: true,
      );
      expect(key, 'guest_xyz');
    });
  });
}
