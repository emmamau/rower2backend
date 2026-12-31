import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_floating_leaderboard.dart';

class _FakeSecureStorageService extends SecureStorageService {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<void> saveLanguage(String lang) async {}

  @override
  Future<String?> readString(String key) async => _values[key];

  @override
  Future<void> writeString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => null;
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient(super.storage);
}

class _FixedFrI18nNotifier extends I18nNotifier {
  _FixedFrI18nNotifier() : super(_FakeSecureStorageService()) {
    state = 'fr';
  }
}

LiveRacerMetric _racer({
  required String userId,
  required String name,
  int lane = 1,
  int dist = 0,
  String status = 'racing',
  int? elapsedTime,
  int? finishedAtMs,
  String? country,
  String? gender,
  int? birthYear,
  String? ageCategory,
}) {
  return LiveRacerMetric(
    lane: lane,
    userId: userId,
    name: name,
    dist: dist,
    split: 120,
    watts: 200,
    spm: 28,
    country: country,
    gender: gender,
    birthYear: birthYear,
    ageCategory: ageCategory,
    status: status,
    elapsedTime: elapsedTime,
    finishedAtMs: finishedAtMs,
  );
}

Widget _wrap(
  Widget child, {
  _FakeSecureStorageService? storage,
}) {
  final fakeStorage = storage ?? _FakeSecureStorageService();
  return ProviderScope(
    overrides: [
      secureStorageServiceProvider.overrideWithValue(fakeStorage),
      apiClientProvider.overrideWithValue(_FakeApiClient(fakeStorage)),
      i18nProvider.overrideWith((ref) => _FixedFrI18nNotifier()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 800,
          height: 360,
          child: Stack(children: [child]),
        ),
      ),
    ),
  );
}

void main() {
  group('formatLeaderboardDuration', () {
    test('formats mm:ss and hh:mm:ss and falls back to --:--', () {
      expect(formatLeaderboardDuration(null), '--:--');
      expect(formatLeaderboardDuration(0), '--:--');
      expect(formatLeaderboardDuration(-12), '--:--');
      expect(formatLeaderboardDuration(65), '01:05');
      expect(formatLeaderboardDuration(432), '07:12');
      expect(formatLeaderboardDuration(3912), '1:05:12');
    });
  });

  group('formatLeaderboardPrimaryValue & Gap', () {
    test('shows distance while racing, final time when finished, --:-- fallback, DNF when abandoned', () {
      final leader = _racer(userId: 'u1', name: 'Alice', dist: 2000, status: 'finished', elapsedTime: 400);
      final fin2 = _racer(userId: 'u2', name: 'Bob', dist: 2000, status: 'finished', elapsedTime: 412);
      final finLong = _racer(userId: 'u3', name: 'Long', dist: 2000, status: 'finished', elapsedTime: 475);
      final finNoTime = _racer(userId: 'u4', name: 'NoTime', dist: 2000, status: 'finished', elapsedTime: null);
      final racing = _racer(userId: 'u5', name: 'Cara', dist: 1540, status: 'racing');
      final dnf = _racer(userId: 'u6', name: 'Dan', dist: 800, status: 'abandoned', elapsedTime: 210);

      expect(formatLeaderboardPrimaryValue(leader), '06:40');
      expect(formatLeaderboardPrimaryValue(fin2), '06:52');
      expect(formatLeaderboardPrimaryValue(finLong), '07:55');
      expect(formatLeaderboardPrimaryValue(finNoTime), '--:--');
      expect(formatLeaderboardPrimaryValue(racing), '1540m');
      expect(formatLeaderboardPrimaryValue(dnf), 'DNF');

      expect(
        formatLeaderboardGapValue(racer: leader, leader: leader, index: 0, firstLabel: '1er'),
        '1er',
      );
      expect(
        formatLeaderboardGapValue(racer: fin2, leader: leader, index: 1, firstLabel: '1er'),
        '+12s',
      );
      expect(
        formatLeaderboardGapValue(racer: finLong, leader: leader, index: 2, firstLabel: '1er'),
        '+1:15',
      );
      expect(
        formatLeaderboardGapValue(racer: finNoTime, leader: leader, index: 3, firstLabel: '1er'),
        '--',
      );
      expect(
        formatLeaderboardGapValue(racer: racing, leader: leader, index: 4, firstLabel: '1er'),
        '-460m',
      );
      expect(
        formatLeaderboardGapValue(racer: dnf, leader: leader, index: 5, firstLabel: '1er'),
        '',
      );
    });
  });

  testWidgets('RegattaFloatingLeaderboard sorts finished by ascending time, racing by descending dist, abandoned last, with no overflow on 800x360', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final racers = [
      _racer(userId: 'u_dnf', name: 'Abandonné Très Long Nom', lane: 5, dist: 1900, status: 'abandoned', elapsedTime: 300),
      _racer(userId: 'u_race_slow', name: 'EnCourse Slow', lane: 4, dist: 1200, status: 'racing'),
      _racer(userId: 'u_fin_slow', name: 'Arrivé Second Nom Très Long', lane: 3, dist: 2000, status: 'finished', elapsedTime: 3912),
      _racer(userId: 'u_race_fast', name: 'EnCourse Fast', lane: 2, dist: 1650, status: 'racing'),
      _racer(userId: 'u_fin_fast', name: 'Arrivé Premier', lane: 1, dist: 2000, status: 'finished', elapsedTime: 402),
    ];

    await tester.pumpWidget(_wrap(RegattaFloatingLeaderboard(
      racers: racers,
      myUserId: 'u_race_fast',
      followedUserId: 'u_race_fast',
      onSelectRacer: (_) {},
      onClose: () {},
    )));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final cardFinder = find.byKey(const Key('floating_leaderboard_card'));
    expect(cardFinder, findsOneWidget);
    final cardDeco = tester.widget<Container>(cardFinder).decoration as BoxDecoration;
    expect(cardDeco.color!.opacity, lessThan(0.70));
    expect(cardDeco.color!.opacity, greaterThanOrEqualTo(0.45));
    expect(find.text('06:42'), findsOneWidget);
    expect(find.text('1:05:12'), findsOneWidget);
    expect(find.text('1650m'), findsOneWidget);
    expect(find.text('1200m'), findsOneWidget);
    expect(find.text('DNF'), findsOneWidget);
    expect(find.text('-350m'), findsOneWidget);
    expect(find.text('-800m'), findsOneWidget);

    // Order verification: finished fastest -> finished slowest -> racing farthest -> racing nearest -> DNF
    final yFin1 = tester.getTopLeft(find.text('06:42')).dy;
    final yFin2 = tester.getTopLeft(find.text('1:05:12')).dy;
    final yRace1 = tester.getTopLeft(find.text('1650m')).dy;
    final yRace2 = tester.getTopLeft(find.text('1200m')).dy;
    final yDnf = tester.getTopLeft(find.text('DNF')).dy;
    expect(yFin1 < yFin2, isTrue);
    expect(yFin2 < yRace1, isTrue);
    expect(yRace1 < yRace2, isTrue);
    expect(yRace2 < yDnf, isTrue);
  });

  group('computeFloatingLeaderboardFollowOffset', () {
    test('centers target row in viewport and clamps cleanly at bounds', () {
      expect(
        computeFloatingLeaderboardFollowOffset(
          targetIndex: 0,
          itemExtent: 30.0,
          viewportExtent: 210.0,
          maxScrollExtent: 540.0,
        ),
        0.0,
      );
      expect(
        computeFloatingLeaderboardFollowOffset(
          targetIndex: 10,
          itemExtent: 30.0,
          viewportExtent: 210.0,
          maxScrollExtent: 540.0,
        ),
        closeTo(214.0, 0.01),
      );
      expect(
        computeFloatingLeaderboardFollowOffset(
          targetIndex: 24,
          itemExtent: 30.0,
          viewportExtent: 210.0,
          maxScrollExtent: 540.0,
        ),
        540.0,
      );
    });
  });

  testWidgets('follow-player icon in header is disabled by default, persists toggle, and auto-scrolls to player in large leaderboard', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = _FakeSecureStorageService();
    final racers = List<LiveRacerMetric>.generate(
      25,
      (i) => _racer(
        userId: 'u_${i + 1}',
        name: 'Rower ${i + 1}',
        lane: i + 1,
        dist: 480 - (i * 15),
        status: 'in_progress',
      ),
    );

    await tester.pumpWidget(
      _wrap(
        RegattaFloatingLeaderboard(
          racers: racers,
          myUserId: 'u_20',
          followedUserId: 'u_20',
          onSelectRacer: (_) {},
          onClose: () {},
        ),
        storage: storage,
      ),
    );
    await tester.pumpAndSettle();

    // Par défaut désactivé : icône inactive et le joueur 20e n'est pas auto-centré
    final toggleFinder = find.byKey(const Key('floating_leaderboard_follow_toggle'));
    expect(toggleFinder, findsOneWidget);
    expect(find.byIcon(Icons.location_searching), findsOneWidget);
    expect(find.byIcon(Icons.my_location), findsNothing);
    expect(find.text('Rower 20 (Vous)'), findsNothing);

    // Activation du suivi : l'icône s'allume et la liste défile jusqu'au joueur 20e
    await tester.tap(toggleFinder);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.my_location), findsOneWidget);
    expect(find.text('Rower 20 (Vous)'), findsOneWidget);

    // Vérifier la persistance après redémarrage à froid
    final persistedOn = RegattaPreferencesNotifier(storage, _FakeApiClient(storage));
    await persistedOn.ensureLoaded();
    expect(persistedOn.state.followPlayerInFloatingLeaderboard, isTrue);

    // Désactivation du suivi : persiste aussi à false
    await tester.tap(toggleFinder);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.location_searching), findsOneWidget);
    final persistedOff = RegattaPreferencesNotifier(storage, _FakeApiClient(storage));
    await persistedOff.ensureLoaded();
    expect(persistedOff.state.followPlayerInFloatingLeaderboard, isFalse);
  });

  group('3D leaderboard demographic meta (flag, gender, age category)', () {
    test('converts ISO codes and country names to flag emoji, gender kinds, and age categories', () {
      expect(countryToFlagEmoji('fr'), '🇫🇷');
      expect(countryToFlagEmoji('DE'), '🇩🇪');
      expect(countryToFlagEmoji('France'), '🇫🇷');
      expect(countryToFlagEmoji('Allemagne'), '🇩🇪');
      expect(countryToFlagEmoji('United Kingdom'), '🇬🇧');
      expect(countryToFlagEmoji(''), isNull);

      expect(normalizeRacerGender('M'), RacerGenderKind.male);
      expect(normalizeRacerGender('homme'), RacerGenderKind.male);
      expect(normalizeRacerGender('F'), RacerGenderKind.female);
      expect(normalizeRacerGender('femme'), RacerGenderKind.female);
      expect(normalizeRacerGender('Autre'), RacerGenderKind.other);

      expect(resolveRacerAgeCategory(birthYear: 2010, referenceYear: 2026), 'U19');
      expect(resolveRacerAgeCategory(birthYear: 2000, referenceYear: 2026), 'Senior');
      expect(resolveRacerAgeCategory(birthYear: 1990, referenceYear: 2026), 'Master A');
      expect(resolveRacerAgeCategory(birthYear: 1980, referenceYear: 2026), 'Master B');
      expect(resolveRacerAgeCategory(birthYear: 1970, referenceYear: 2026), 'Master C');
      expect(resolveRacerAgeCategory(birthYear: 1960, referenceYear: 2026), 'Master D+');
    });

    testWidgets('renders flag, gender icon and age category in parentheses only when showPlayerMeta is true', (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final racers = [
        _racer(
          userId: 'u_fr',
          name: 'Manu',
          lane: 1,
          dist: 350,
          country: 'fr',
          gender: 'M',
          birthYear: 1982,
          ageCategory: 'Master B',
        ),
        _racer(
          userId: 'u_de',
          name: 'Lena',
          lane: 2,
          dist: 310,
          country: 'de',
          gender: 'F',
          birthYear: 1998,
          ageCategory: 'Senior',
        ),
      ];

      // Off par défaut : ni drapeau, ni icône sexe, ni catégorie
      await tester.pumpWidget(
        _wrap(
          RegattaFloatingLeaderboard(
            racers: racers,
            myUserId: 'u_fr',
            followedUserId: 'u_fr',
            showPlayerMeta: false,
            onSelectRacer: (_) {},
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('🇫🇷'), findsNothing);
      expect(find.byIcon(Icons.male), findsNothing);
      expect(find.text('Master B'), findsNothing);

      // Activé : drapeaux, icônes homme/femme et catégories affichés entre parenthèses sans overflow
      await tester.pumpWidget(
        _wrap(
          RegattaFloatingLeaderboard(
            racers: racers,
            myUserId: 'u_fr',
            followedUserId: 'u_fr',
            showPlayerMeta: true,
            onSelectRacer: (_) {},
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('🇫🇷'), findsOneWidget);
      expect(find.text('🇩🇪'), findsOneWidget);
      expect(find.byIcon(Icons.male), findsOneWidget);
      expect(find.byIcon(Icons.female), findsOneWidget);
      expect(find.text('Master B'), findsOneWidget);
      expect(find.text('Senior'), findsOneWidget);
    });
  });

  group('Leader / last-place ranking invariants', () {
    test('computeLiveRankAndGaps never reports rank 1 when myUserId is missing and ranks last player accurately', () {
      final racers = [
        _racer(userId: 'u_fast', name: 'Fast', lane: 2, dist: 450, status: 'in_progress'),
        _racer(userId: 'u_mid', name: 'Mid', lane: 3, dist: 320, status: 'in_progress'),
        _racer(userId: 'u_last', name: 'MeLast', lane: 1, dist: 120, status: 'in_progress'),
      ];

      final unknownRank = computeLiveRankAndGaps(racers, 'usr_unmatched_alias');
      expect(unknownRank.myRank, 0);
      expect(unknownRank.totalRacers, 3);

      final lastRank = computeLiveRankAndGaps(racers, 'u_last');
      expect(lastRank.myRank, 3);
      expect(lastRank.totalRacers, 3);
      expect(lastRank.distToLeader, 330);
    });

    test('compareRacersForRanking uses finishedAtMs before elapsedTime fallback so a late finisher never jumps to 1st', () {
      final earlyFinisherNoElapsed = _racer(
        userId: 'u_early',
        name: 'EarlyGuest',
        lane: 2,
        dist: 500,
        status: 'finished',
        elapsedTime: 0,
        finishedAtMs: 1700000100000,
      );
      final lateFinisherWithElapsed = _racer(
        userId: 'u_late',
        name: 'LateMe',
        lane: 1,
        dist: 500,
        status: 'finished',
        elapsedTime: 185,
        finishedAtMs: 1700000185000,
      );

      final sorted = [lateFinisherWithElapsed, earlyFinisherNoElapsed]
        ..sort(compareRacersForRanking);
      expect(sorted.first.userId, 'u_early');
      expect(sorted.last.userId, 'u_late');
    });

    test('formatLeaderboardGapValue does not crown a 0m waiting player as 1er', () {
      final atZero = _racer(userId: 'u_zero', name: 'Waiting', lane: 1, dist: 0, status: 'in_progress');
      expect(
        formatLeaderboardGapValue(racer: atZero, leader: atZero, index: 0, firstLabel: '1er'),
        '--',
      );
    });
  });
}
