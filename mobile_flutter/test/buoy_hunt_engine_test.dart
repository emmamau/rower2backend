import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/buoy_hunt/models/buoy_hunt_engine.dart';

/// Rameur de test : avance d'un mètre et d'une seconde par paquet.
class _Rower {
  final BuoyHuntEngine engine = BuoyHuntEngine();
  DateTime now = DateTime(2027, 1, 1);
  int distance = 0;
  int strokes = 0;

  _Rower() {
    engine.onMetrics(const RowingMetrics(), now);
  }

  void row(int meters, {int watts = 0, double spm = 20}) {
    for (var i = 0; i < meters; i++) {
      now = now.add(const Duration(seconds: 1));
      distance++;
      strokes++;
      engine.onMetrics(
        RowingMetrics(
          instantPower: watts,
          strokeRate: spm,
          totalDistance: distance,
          strokeCount: strokes,
        ),
        now,
      );
    }
  }
}

void main() {
  test('les objectifs alternent puissance et cadence en augmentant', () {
    final targets = [for (var n = 1; n <= 4; n++) BuoyLevel.forNumber(n)];
    expect(targets.map((l) => l.target), [100, 22, 120, 24]);
    expect(targets.map((l) => l.kind), [
      BuoyLevelKind.power,
      BuoyLevelKind.cadence,
      BuoyLevelKind.power,
      BuoyLevelKind.cadence,
    ]);
  });

  test('départ au premier coup de rame', () {
    final r = _Rower();
    expect(r.engine.phase, BuoyHuntPhase.waitingFirstStroke);
    r.row(1, watts: 100);
    expect(r.engine.phase, BuoyHuntPhase.rowing);
    expect(r.engine.distance, 0);
  });

  test('un niveau sans faute rapporte les watts plus 50 %', () {
    final r = _Rower()..row(121, watts: 110);
    expect(r.engine.phase, BuoyHuntPhase.levelSummary);
    expect(r.engine.caughtCount, 10);
    expect(r.engine.score, 1650);
  });

  test('sous la puissance cible la balise coule', () {
    final r = _Rower()..row(31, watts: 100);
    expect(r.engine.buoys.first, BuoyState.caught);
    r.row(10, watts: 80);
    expect(r.engine.buoys[1], BuoyState.sunk);
    expect(r.engine.score, 100);
  });

  test('un creux de moins de 2 s est toléré', () {
    final r = _Rower()..row(30, watts: 130);
    r.row(1, watts: 90);
    expect(r.engine.buoys.first, BuoyState.caught);
    expect(r.engine.score, 130);
  });

  test('aucune balise attrapée : partie terminée', () {
    final r = _Rower()..row(121, watts: 50);
    expect(r.engine.phase, BuoyHuntPhase.gameOver);
    expect(r.engine.score, 0);
    expect(r.engine.runLevels, [<int>[]]);
  });

  test('niveau cadence, puis la distance ramée pendant le bilan est ignorée', () {
    final r = _Rower()..row(121, watts: 100);
    r.row(50, watts: 100);
    r.engine.startNextLevel(r.now);
    expect(r.engine.distance, 0);

    r.row(30, watts: 150, spm: 23);
    expect(r.engine.buoys.first, BuoyState.caught);
    r.row(10, watts: 150, spm: 28);
    expect(r.engine.buoys[1], BuoyState.sunk);
    expect(r.engine.score, 1650);
  });

  test("l'inactivité termine la partie en gardant les balises acquises", () {
    final r = _Rower()..row(31, watts: 100);
    r.engine.tick(r.now.add(BuoyHuntEngine.idleLimit));
    expect(r.engine.phase, BuoyHuntPhase.gameOver);
    expect(r.engine.score, 100);
  });
}
