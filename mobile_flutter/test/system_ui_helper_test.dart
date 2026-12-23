import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/core/utils/system_ui_helper.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_hud_overlay.dart';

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

DisplayFeature _cutout(Rect bounds) => DisplayFeature(
      bounds: bounds,
      type: DisplayFeatureType.cutout,
      state: DisplayFeatureState.unknown,
    );

void main() {
  group('SystemUiHelper.computeCutoutOnlyPadding', () {
    test('landscape square punch-hole on left edge produces left padding only',
        () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(800, 360),
        displayFeatures: [_cutout(const Rect.fromLTWH(0, 164, 32, 32))],
      );

      expect(padding, const EdgeInsets.only(left: 32));
    });

    test('landscape slightly wider-than-tall punch-hole below vertical center produces left padding only',
        () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(800, 360),
        displayFeatures: [_cutout(const Rect.fromLTWH(6, 170, 34, 30))],
      );

      expect(padding, const EdgeInsets.only(left: 40));
    });

    test('landscape square punch-hole on right edge produces right padding only',
        () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(800, 360),
        displayFeatures: [_cutout(const Rect.fromLTWH(768, 164, 32, 32))],
      );

      expect(padding, const EdgeInsets.only(right: 32));
    });

    test('landscape corner punch-hole prefers lateral edge to preserve height',
        () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(800, 360),
        displayFeatures: [_cutout(const Rect.fromLTWH(10, 10, 30, 30))],
      );

      expect(padding, const EdgeInsets.only(left: 40));
    });

    test('portrait top punch-hole produces top padding only', () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(360, 800),
        displayFeatures: [_cutout(const Rect.fromLTWH(164, 6, 32, 32))],
      );

      expect(padding, const EdgeInsets.only(top: 38));
    });

    test('portrait bottom cutout produces bottom padding only', () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(360, 800),
        displayFeatures: [_cutout(const Rect.fromLTWH(164, 762, 32, 32))],
      );

      expect(padding, const EdgeInsets.only(bottom: 38));
    });

    test('ignores non-cutout display features', () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(800, 360),
        displayFeatures: const [
          DisplayFeature(
            bounds: Rect.fromLTWH(395, 0, 10, 360),
            type: DisplayFeatureType.hinge,
            state: DisplayFeatureState.postureFlat,
          ),
        ],
      );

      expect(padding, EdgeInsets.zero);
    });

    test('respects disabled edge flags', () {
      final padding = SystemUiHelper.computeCutoutOnlyPadding(
        size: const Size(800, 360),
        displayFeatures: [_cutout(const Rect.fromLTWH(0, 164, 32, 32))],
        left: false,
      );

      expect(padding, EdgeInsets.zero);
    });
  });

  group('Regatta3DHudOverlay bottom anchoring', () {
    testWidgets(
      'keeps bottom HUD cards anchored to bottom edge with left punch-hole cutout and transient system bars',
      (tester) async {
        const screenSize = Size(800, 360);
        await tester.binding.setSurfaceSize(screenSize);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final storage = _FakeStorageService();
        final api = _FakeApiClient(storage);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(storage),
              apiClientProvider.overrideWithValue(api),
            ],
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: screenSize,
                  // Simule des barres système Android temporaires affichées par swipe.
                  padding: EdgeInsets.only(top: 24, right: 48),
                  viewPadding: EdgeInsets.only(top: 24, right: 48),
                  // Simule un poinçon caméra circulaire sur le bord gauche en paysage.
                  displayFeatures: [
                    DisplayFeature(
                      bounds: Rect.fromLTWH(0, 164, 32, 32),
                      type: DisplayFeatureType.cutout,
                      state: DisplayFeatureState.unknown,
                    ),
                  ],
                ),
                child: Scaffold(
                  body: Stack(
                    fit: StackFit.expand,
                    children: [
                      Regatta3DHudOverlay(
                        sessionState: const RaceSessionState(
                          phase: RacePhase.lobbyWaiting,
                          isPrivateSalon: true,
                        ),
                        metrics: const RowingMetrics(),
                        prefs: const RegattaPreferences(),
                        myUserId: 'u-test',
                        isLeaderboardOpen: false,
                        onExit3D: () {},
                        onToggleCockpit: () {},
                        onCycleCamera: () {},
                        onToggleLeaderboard: () {},
                        onSelectFollow: () {},
                        onOpenSettings: () {},
                        onLeaveRace: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final leftCardRect =
            tester.getRect(find.byKey(const Key('hud_3d_left_card')));
        final rightCardRect =
            tester.getRect(find.byKey(const Key('hud_3d_right_card')));

        // Aligné à 8px du bord inférieur (et non repoussé au milieu de l'écran).
        expect(leftCardRect.bottom, closeTo(screenSize.height - 8, 1.0));
        expect(rightCardRect.bottom, closeTo(screenSize.height - 8, 1.0));
        // Marge gauche protégeant le poinçon caméra (32 + 12 = 44).
        expect(leftCardRect.left, closeTo(44, 1.0));
      },
    );
  });
}
