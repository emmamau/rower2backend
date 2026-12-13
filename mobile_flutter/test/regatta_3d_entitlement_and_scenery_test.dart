import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';

void main() {
  group('UserProfile.canAccess3DView', () {
    test('grants Hot Start 3D access for free, competitor, elite, and admin users', () {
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
      const eliteUser = UserProfile(
        id: 'u3',
        login: 'elite',
        name: 'Elite',
        isSubscriber: true,
        subscriptionTier: 'club_elite',
      );
      const adminUser = UserProfile(
        id: 'admin1',
        login: 'admin',
        name: 'Admin',
        isAdmin: true,
        subscriptionTier: 'free',
      );
      expect(freeUser.canAccess3DView, isTrue);
      expect(compUser.canAccess3DView, isTrue);
      expect(eliteUser.canAccess3DView, isTrue);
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
      expect(Regatta3DScenery.fromString('delft'), Regatta3DScenery.delft);
      expect(Regatta3DScenery.fromString('delft_nl'), Regatta3DScenery.delft);
      expect(Regatta3DScenery.fromString('pays-bas'), Regatta3DScenery.delft);
      expect(Regatta3DScenery.fromString('unknown'), Regatta3DScenery.nature);
    });
  });
}
