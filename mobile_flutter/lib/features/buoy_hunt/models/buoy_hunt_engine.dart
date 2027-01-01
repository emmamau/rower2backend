import 'dart:math' as math;

import '../../ble/models/rowing_metrics.dart';

/// Moteur du jeu « Chasse aux balises » (Dart pur, horloge injectée).
///
/// Les règles de score sont partagées avec `backend/src/services/buoy-game.service.ts`,
/// qui recalcule le total à partir des watts de chaque balise.
enum BuoyLevelKind { power, cadence }

enum BuoyState { pending, caught, sunk }

enum BuoyHuntPhase { waitingFirstStroke, rowing, levelSummary, gameOver }

/// Niveaux impairs : puissance (100 W, +20 W). Niveaux pairs : cadence (22 spm, +2).
class BuoyLevel {
  final int number;
  final BuoyLevelKind kind;
  final int target;

  const BuoyLevel._(this.number, this.kind, this.target);

  factory BuoyLevel.forNumber(int number) {
    return number.isOdd
        ? BuoyLevel._(number, BuoyLevelKind.power, 100 + 20 * ((number - 1) ~/ 2))
        : BuoyLevel._(number, BuoyLevelKind.cadence, math.min(40, 22 + 2 * ((number - 2) ~/ 2)));
  }
}

class BuoyHuntEngine {
  static const int buoysPerLevel = 10;
  static const double buoySpacingM = 10;

  /// Distance d'élan avant la première balise, pour se caler sur le nouvel objectif.
  static const double leadInM = 30;
  static const double cadenceTolerance = 2;

  /// Un coup de rame irrégulier ne coule pas la balise : la zone reste acquise ce délai.
  static const Duration grace = Duration(seconds: 2);

  /// Sans avancer pendant ce délai, la partie s'arrête.
  static const Duration idleLimit = Duration(seconds: 20);

  static const int maxLevels = 60;
  static const int maxWatts = 1500;

  /// Saut de distance maximal accepté entre deux paquets (reconnexion BLE).
  static const int _maxStepM = 30;

  BuoyHuntPhase _phase = BuoyHuntPhase.waitingFirstStroke;
  BuoyLevel _level = BuoyLevel.forNumber(1);
  final List<BuoyState> _buoys = List.filled(buoysPerLevel, BuoyState.pending);
  final List<List<int>> _finishedLevels = [];
  List<int> _caught = [];
  double _distance = 0;
  int _next = 0;

  int? _lastTotalDistance;
  int _baseStrokes = 0;
  DateTime? _lastMoveAt;
  DateTime? _lastInZoneAt;
  int _lastInZoneWatts = 0;
  bool _inZone = false;

  BuoyHuntPhase get phase => _phase;
  BuoyLevel get level => _level;
  List<BuoyState> get buoys => List.unmodifiable(_buoys);

  /// Distance parcourue dans le niveau courant.
  double get distance => _distance;
  bool get inZone => _inZone;
  int get caughtCount => _caught.length;

  static double buoyPosition(int index) => leadInM + buoySpacingM * index;

  static int bonusFor(List<int> caught) =>
      caught.length == buoysPerLevel ? (_sum(caught) / 2).round() : 0;

  static int pointsFor(List<int> caught) => _sum(caught) + bonusFor(caught);

  static int _sum(List<int> values) => values.fold(0, (a, b) => a + b);

  /// Watts par balise, niveau par niveau (format attendu par le serveur).
  List<List<int>> get runLevels => [
        ..._finishedLevels,
        if (_phase == BuoyHuntPhase.rowing) List<int>.of(_caught),
      ];

  int get score => runLevels.fold(0, (total, caught) => total + pointsFor(caught));

  List<int> get lastLevelCaught => _finishedLevels.isEmpty ? const [] : _finishedLevels.last;

  void onMetrics(RowingMetrics m, DateTime now) {
    final previous = _lastTotalDistance;
    _lastTotalDistance = m.totalDistance;
    if (previous == null) {
      _baseStrokes = m.strokeCount;
      return;
    }
    final step = (m.totalDistance - previous).clamp(0, _maxStepM);

    if (_phase == BuoyHuntPhase.waitingFirstStroke) {
      // Départ au premier coup de rame, sans décompte.
      if (m.strokeCount > _baseStrokes || (step > 0 && m.instantPower > 0)) {
        _phase = BuoyHuntPhase.rowing;
        _lastMoveAt = now;
        _updateZone(m, now);
      }
      _baseStrokes = math.min(_baseStrokes, m.strokeCount);
      return;
    }
    if (_phase != BuoyHuntPhase.rowing) return;

    _updateZone(m, now);
    if (step <= 0) return;
    _lastMoveAt = now;
    _distance += step;

    while (_next < buoysPerLevel && _distance >= buoyPosition(_next)) {
      _resolveNextBuoy(m, now);
    }
    if (_next == buoysPerLevel) _finishLevel();
  }

  /// À appeler périodiquement : arrête la partie si le rameur ne bouge plus.
  void tick(DateTime now) {
    final last = _lastMoveAt;
    if (_phase == BuoyHuntPhase.rowing && last != null && now.difference(last) >= idleLimit) {
      stop();
    }
  }

  /// Termine la partie (inactivité ou abandon) en conservant les balises acquises.
  void stop() {
    if (_phase == BuoyHuntPhase.gameOver) return;
    if (_phase == BuoyHuntPhase.rowing) _finishedLevels.add(List<int>.of(_caught));
    _phase = BuoyHuntPhase.gameOver;
  }

  /// Ferme le bilan du niveau. La distance ramée pendant le bilan ne compte pas.
  void startNextLevel(DateTime now) {
    if (_phase != BuoyHuntPhase.levelSummary) return;
    _level = BuoyLevel.forNumber(_level.number + 1);
    _buoys.fillRange(0, buoysPerLevel, BuoyState.pending);
    _caught = [];
    _distance = 0;
    _next = 0;
    _lastInZoneAt = null;
    _inZone = false;
    _lastMoveAt = now;
    _phase = BuoyHuntPhase.rowing;
  }

  void _updateZone(RowingMetrics m, DateTime now) {
    final watts = m.instantPower;
    _inZone = switch (_level.kind) {
      BuoyLevelKind.power => watts >= _level.target,
      BuoyLevelKind.cadence =>
        watts > 0 && (m.strokeRate - _level.target).abs() <= cadenceTolerance,
    };
    if (_inZone) {
      _lastInZoneAt = now;
      _lastInZoneWatts = math.min(watts, maxWatts);
    }
  }

  void _resolveNextBuoy(RowingMetrics m, DateTime now) {
    final since = _lastInZoneAt;
    final caught = _inZone || (since != null && now.difference(since) <= grace);
    if (caught) {
      _caught.add(_inZone ? math.min(m.instantPower, maxWatts) : _lastInZoneWatts);
    }
    _buoys[_next] = caught ? BuoyState.caught : BuoyState.sunk;
    _next++;
  }

  void _finishLevel() {
    _finishedLevels.add(List<int>.of(_caught));
    _phase = _caught.isEmpty || _level.number >= maxLevels
        ? BuoyHuntPhase.gameOver
        : BuoyHuntPhase.levelSummary;
  }
}
