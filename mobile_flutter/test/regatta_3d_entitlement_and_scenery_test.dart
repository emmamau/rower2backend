import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';

void main() {
  group('UserProfile.canAccess3DView', () {
    test('denies access for free and competitor tiers', () {
      const freeUser = UserProfile(
        id: 'u1',
        login: 'free',
        name: 'Free',
        subscriptionTier: 'free',
      );
      const compUser = UserProfile(
        id: 'u2',
        login: 'comp',
        name: 'Comp',
        isSubscriber: true,
        subscriptionTier: 'competitor',
      );
      const interUser = UserProfile(
        id: 'u3',
        login: 'inter',
        name: 'Inter',
        isSubscriber: true,
        subscriptionTier: 'intermediate',
      );
      expect(freeUser.canAccess3DView, isFalse);
      expect(compUser.canAccess3DView, isFalse);
      expect(interUser.canAccess3DView, isFalse);
    });

    test('grants access for Club/Elite aliases and admins', () {
      for (final tier in ['club_elite', 'premium', 'pro', 'elite_pro', 'CLUB_ELITE']) {
        final user = UserProfile(
          id: 'u_$tier',
          login: tier,
          name: tier,
          isSubscriber: true,
          subscriptionTier: tier,
        );
        expect(user.canAccess3DView, isTrue, reason: 'tier $tier should have 3D access');
      }

      const adminUser = UserProfile(
        id: 'admin1',
        login: 'admin',
        name: 'Admin',
        isAdmin: true,
        subscriptionTier: 'free',
      );
      expect(adminUser.canAccess3DView, isTrue);
    });
  });

  group('RegattaPreferences 3D scenery and night lighting', () {
    test('parses and serializes all sceneries and night lighting', () {
      for (final scenery in Regatta3DScenery.values) {
        final prefs = RegattaPreferences(
          enable3DView: true,
          lighting3D: Regatta3DLighting.night,
          scenery3D: scenery,
        );
        final roundTrip = RegattaPreferences.fromMap(prefs.toMap());
        expect(roundTrip.enable3DView, isTrue);
        expect(roundTrip.lighting3D, Regatta3DLighting.night);
        expect(roundTrip.scenery3D, scenery);
      }

      expect(Regatta3DScenery.fromString('new_york'), Regatta3DScenery.newYork);
      expect(Regatta3DScenery.fromString('venise'), Regatta3DScenery.venice);
      expect(Regatta3DScenery.fromString('le_caire'), Regatta3DScenery.cairo);
      expect(Regatta3DScenery.fromString('london'), Regatta3DScenery.london);
      expect(Regatta3DScenery.fromString('londres'), Regatta3DScenery.london);
      expect(Regatta3DScenery.fromString('istanbul'), Regatta3DScenery.istanbul);
      expect(Regatta3DScenery.fromString('unknown'), Regatta3DScenery.nature);
    });
  });
}
