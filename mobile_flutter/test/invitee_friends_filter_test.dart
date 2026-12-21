import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/private_rooms/models/room_creation_prefs.dart';
import 'package:rower_race_mobile/features/private_rooms/widgets/invitee_autocomplete_field.dart';

class _FakeSecureStorageService extends SecureStorageService {
  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<void> saveLanguage(String lang) async {}
}

class _FixedFrI18nNotifier extends I18nNotifier {
  _FixedFrI18nNotifier(super.storage) {
    state = 'fr';
  }
}

class _FakeApiClient extends ApiClient {
  final List<Map<String, dynamic>> calls = [];
  List<Map<String, dynamic>> nextUsers = const [];

  _FakeApiClient(super.storage);

  @override
  Future<Response> searchUsersByPseudo(
    String query, {
    int limit = 10,
    bool friendsOnly = false,
  }) async {
    calls.add({
      'query': query,
      'limit': limit,
      'friendsOnly': friendsOnly,
    });
    return Response(
      requestOptions: RequestOptions(path: '/api/users/search'),
      statusCode: 200,
      data: {
        'success': true,
        'users': nextUsers,
      },
    );
  }
}

void main() {
  testWidgets(
    'InviteeAutocompleteField toggles friendsOnly, loads friends immediately, shows badges, and avoids landscape overflow',
    (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeStorage = _FakeSecureStorageService();
      final fakeApi = _FakeApiClient(fakeStorage)
        ..nextUsers = [
          {
            'id': 'u_alice',
            'login': 'alice_k',
            'name': 'Alice',
            'currentLeague': 'GOLD',
            'isFriend': true,
          },
          {
            'id': 'u_bob',
            'login': 'bob_r',
            'name': 'Bob',
            'currentLeague': 'SILVER',
            'isFriend': true,
          },
        ];

      bool? lastFriendsOnly;
      List<SelectedInvitee> currentInvitees = const [
        SelectedInvitee(
          value: 'u_alice',
          label: 'alice_k',
          isResolvedUser: true,
          league: 'GOLD',
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(fakeStorage),
            i18nProvider.overrideWith((ref) => _FixedFrI18nNotifier(fakeStorage)),
            apiClientProvider.overrideWithValue(fakeApi),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: InviteeAutocompleteField(
                  invitees: currentInvitees,
                  onChanged: (list) => currentInvitees = list,
                  onFriendsOnlyChanged: (v) => lastFriendsOnly = v,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both pills are rendered without overflow in 800x360 landscape
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.add), findsOneWidget);

      // Tap "Friends only" pill (the one with group icon)
      await tester.tap(find.byIcon(Icons.group));
      await tester.pumpAndSettle();

      expect(lastFriendsOnly, isTrue);
      expect(fakeApi.calls.length, 1);
      expect(fakeApi.calls.first['friendsOnly'], isTrue);
      expect(fakeApi.calls.first['query'], '');
      expect(fakeApi.calls.first['limit'], 100);

      // Manual add button is hidden in friends-only mode
      expect(find.byIcon(Icons.add), findsNothing);

      // Friends list appears, with alice_k marked as already selected
      expect(find.text('alice_k'), findsNWidgets(2)); // chip + suggestion row
      expect(find.text('bob_r'), findsOneWidget);
      expect(find.textContaining('✓'), findsOneWidget);

      // Empty friends result shows explicit empty state
      fakeApi.nextUsers = const [];
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(fakeApi.calls.last['friendsOnly'], isTrue);
      expect(fakeApi.calls.last['query'], 'zzz');
      expect(tester.takeException(), isNull);

      // Switch back to All players and verify "Friend" badge is shown
      fakeApi.nextUsers = [
        {
          'id': 'u_alice',
          'login': 'alice_k',
          'name': 'Alice',
          'currentLeague': 'GOLD',
          'isFriend': true,
        },
        {
          'id': 'u_stranger',
          'login': 'stranger_x',
          'name': 'Stranger',
          'currentLeague': 'BRONZE',
          'isFriend': false,
        },
      ];
      await tester.enterText(find.byType(TextField), 'al');
      await tester.tap(find.text('Tous les joueurs'));
      await tester.pumpAndSettle();

      expect(lastFriendsOnly, isFalse);
      expect(find.byIcon(Icons.add), findsOneWidget);
      expect(find.text('Ami'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('RoomCreationModePrefs preserves optional friendsOnly field', () {
    const withFlag = RoomCreationModePrefs(friendsOnly: true);
    final roundTripped = RoomCreationModePrefs.fromJson(withFlag.toJson());
    expect(roundTripped.friendsOnly, isTrue);

    final restored = roundTripped.resolveForRestore();
    expect(restored.friendsOnly, isTrue);

    final legacy = RoomCreationModePrefs.fromJson({'targetDistance': 2000});
    expect(legacy.friendsOnly, isNull);
  });
}
