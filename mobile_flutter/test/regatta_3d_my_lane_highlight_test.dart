import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_settings_sheet.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_water_3d_view.dart';

class _FakeStorageService extends SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => 'u-test';

  @override
  Future<String?> getLanguage() async => 'fr';
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient(SecureStorageService storage) : super(storage);
}

void main() {
  group('3D player water lane highlight preferences', () {
    test('defaults to enabled with cyan highlight color and round-trips via map', () {
      const defaults = RegattaPreferences();
      expect(defaults.highlightMyLane3D, isTrue);
      expect(defaults.enableSpeaker3D, isTrue);
      expect(defaults.showLeaderboardPlayerMeta3D, isTrue);
      // Réglage absent (ancien stockage) -> actif ; désactivation explicite conservée
      expect(RegattaPreferences.fromMap(const {}).showLeaderboardPlayerMeta3D, isTrue);
      expect(
        RegattaPreferences.fromMap(const {'highlightMyLane3D': false}).highlightMyLane3D,
        isFalse,
      );
      expect(defaults.myLaneHighlightColor3D, const Color(0xFF00E5FF));

      final custom = defaults.copyWith(
        highlightMyLane3D: true,
        myLaneHighlightColor3D: const Color(0xFFFFD600),
      );
      final restored = RegattaPreferences.fromMap(custom.toMap());
      expect(restored.highlightMyLane3D, isTrue);
      expect(restored.myLaneHighlightColor3D, const Color(0xFFFFD600));
    });

    test('persists toggle and color locally across reload and syncFromBackend', () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);

      final n1 = RegattaPreferencesNotifier(storage, api);
      await n1.ensureLoaded();
      n1.setHighlightMyLane3D(true);
      n1.setMyLaneHighlightColor3D(const Color(0xFF10B981));
      await Future<void>.delayed(Duration.zero);

      // Simulate cold start with a fresh notifier on the same storage
      final n2 = RegattaPreferencesNotifier(storage, api);
      await n2.ensureLoaded();
      expect(n2.state.highlightMyLane3D, isTrue);
      expect(n2.state.myLaneHighlightColor3D, const Color(0xFF10B981));

      // Backend sync must keep local mobile 3D lane highlight settings intact
      await n2.syncFromBackend(const RegattaPreferences());
      expect(n2.state.highlightMyLane3D, isTrue);
      expect(n2.state.myLaneHighlightColor3D, const Color(0xFF10B981));
    });

    test('resolveHighlightedPlayerLane handles player boat, assigned lane, and spectator mode', () {
      expect(
        resolveHighlightedPlayerLane(
          myBoatLane: 3,
          myAssignedLane: 5,
          maxLanes: 8,
        ),
        3,
      );
      expect(
        resolveHighlightedPlayerLane(
          myBoatLane: null,
          myAssignedLane: 4,
          maxLanes: 8,
        ),
        4,
      );
      expect(
        resolveHighlightedPlayerLane(
          myBoatLane: 12,
          myAssignedLane: 0,
          maxLanes: 6,
        ),
        6,
      );
      expect(
        resolveHighlightedPlayerLane(
          myBoatLane: null,
          myAssignedLane: 0,
          maxLanes: 8,
        ),
        isNull,
      );
    });

    testWidgets('RegattaSettingsSheet toggles highlight and selects color swatch',
        (tester) async {
      tester.view.physicalSize = const Size(844, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      final notifier = RegattaPreferencesNotifier(storage, api);
      await notifier.ensureLoaded();
      notifier.setHighlightMyLane3D(false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
            regattaPreferencesProvider.overrideWith((_) => notifier),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: RegattaSettingsSheet(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final toggleFinder = find.byKey(const Key('settings_3d_highlight_lane_switch'));
      await tester.ensureVisible(toggleFinder);
      await tester.pump();
      expect(toggleFinder, findsOneWidget);
      expect(notifier.state.highlightMyLane3D, isFalse);

      await tester.tap(toggleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(notifier.state.highlightMyLane3D, isTrue);

      final goldFinder = find.byKey(
        const Key('settings_3d_highlight_lane_color_#ffd600'),
      );
      await tester.ensureVisible(goldFinder);
      await tester.pump();
      expect(goldFinder, findsOneWidget);
      await tester.tap(goldFinder);
      await tester.pump();
      expect(notifier.state.myLaneHighlightColor3D, const Color(0xFFFFD600));
    });
  });
}
