import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/wakelock_service.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../../race/controllers/race_controller.dart';
import '../../race/widgets/virtual_rower_control_bar.dart';
import '../models/buoy_hunt_engine.dart';
import '../widgets/buoy_water_painter.dart';
import 'buoy_leaderboard_screen.dart';

enum _SaveState { none, sending, saved, practice, failed }

class BuoyHuntScreen extends ConsumerStatefulWidget {
  const BuoyHuntScreen({super.key});

  @override
  ConsumerState<BuoyHuntScreen> createState() => _BuoyHuntScreenState();
}

class _BuoyHuntScreenState extends ConsumerState<BuoyHuntScreen> {
  static const Duration _frame = Duration(milliseconds: 50);
  static const int _summarySeconds = 10;

  BuoyHuntEngine _engine = BuoyHuntEngine();
  late final BleFtmsService _ble;
  WakelockService? _wakelock;
  StreamSubscription<RowingMetrics>? _sub;
  ProviderSubscription<RowingMetrics>? _watchSub;

  /// Sans rameur relié au téléphone, les métriques viennent de la montre via le salon.
  late final bool _fromWatch;
  Timer? _timer;
  Timer? _summaryTimer;

  RowingMetrics _metrics = const RowingMetrics();
  double _time = 0;
  double _displayDistance = 0;
  final Map<int, double> _resolved = {};
  int _secondsLeft = _summarySeconds;
  BuoyHuntPhase _lastPhase = BuoyHuntPhase.waitingFirstStroke;

  /// Une partie jouée avec le rameur virtuel n'entre pas au classement.
  bool _usedVirtualRower = false;
  _SaveState _saveState = _SaveState.none;
  Map<String, dynamic>? _saveResult;

  @override
  void initState() {
    super.initState();
    _ble = ref.read(bleFtmsServiceProvider);
    _fromWatch = !_ble.isHardwareOrTestReady && ref.read(garminPairingProvider).isPaired;
    _wakelock = ref.read(wakelockServiceProvider);
    unawaited(_wakelock!.enterRaceScreen());
    _subscribe();
    _timer = Timer.periodic(_frame, (_) => _onFrame());
  }

  void _subscribe() {
    _metrics = _fromWatch ? ref.read(raceControllerProvider).myMetrics : _ble.currentMetrics;
    _usedVirtualRower = _ble.isVirtualRower;
    _engine.onMetrics(_metrics, DateTime.now());
    if (_fromWatch) {
      _watchSub ??= ref.listenManual<RowingMetrics>(
        raceControllerProvider.select((s) => s.myMetrics),
        (_, m) => _onRowerMetrics(m),
      );
    } else {
      _sub ??= _ble.metricsStream.listen(_onRowerMetrics);
    }
  }

  void _onRowerMetrics(RowingMetrics m) {
    _metrics = m;
    _usedVirtualRower = _usedVirtualRower || _ble.isVirtualRower;
    _engine.onMetrics(m, DateTime.now());
    _afterEngineUpdate();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _watchSub?.close();
    _timer?.cancel();
    _summaryTimer?.cancel();
    unawaited(_wakelock?.exitRaceScreen());
    super.dispose();
  }

  void _onFrame() {
    if (!mounted) return;
    _engine.tick(DateTime.now());
    final step = _frame.inMilliseconds / 1000;
    _time += step;
    // La distance du rameur arrive par paliers d'un mètre : on la lisse à l'écran.
    _displayDistance += (_engine.distance - _displayDistance) * 0.2;
    final buoys = _engine.buoys;
    for (var i = 0; i < buoys.length; i++) {
      if (buoys[i] != BuoyState.pending) {
        _resolved[i] = math.min(1.0, (_resolved[i] ?? 0.0) + step);
      }
    }
    _afterEngineUpdate();
    setState(() {});
  }

  /// Réagit aux changements de phase (bilan de niveau, fin de partie).
  void _afterEngineUpdate() {
    final phase = _engine.phase;
    if (phase == _lastPhase) return;
    _lastPhase = phase;

    if (phase == BuoyHuntPhase.levelSummary) {
      HapticFeedback.mediumImpact();
      _secondsLeft = _summarySeconds;
      // Reprise automatique : le joueur garde les mains sur la poignée.
      _summaryTimer?.cancel();
      _summaryTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        _secondsLeft--;
        if (_secondsLeft <= 0) _nextLevel();
      });
    } else if (phase == BuoyHuntPhase.gameOver) {
      _summaryTimer?.cancel();
      HapticFeedback.heavyImpact();
      unawaited(_save());
    }
  }

  void _nextLevel() {
    _summaryTimer?.cancel();
    _resolved.clear();
    _displayDistance = 0;
    _engine.startNextLevel(DateTime.now());
    _lastPhase = _engine.phase;
    if (mounted) setState(() {});
  }

  void _replay() {
    _resolved.clear();
    _displayDistance = 0;
    _saveState = _SaveState.none;
    _saveResult = null;
    _engine = BuoyHuntEngine();
    _lastPhase = _engine.phase;
    _subscribe();
    setState(() {});
  }

  Future<void> _save() async {
    if (_engine.score <= 0) return;
    if (_usedVirtualRower) {
      setState(() => _saveState = _SaveState.practice);
      return;
    }
    final engine = _engine;
    setState(() => _saveState = _SaveState.sending);
    try {
      final res = await ref.read(apiClientProvider).submitBuoyRun(engine.runLevels);
      if (!mounted || engine != _engine) return;
      setState(() {
        _saveState = _SaveState.saved;
        _saveResult = Map<String, dynamic>.from(res.data as Map);
      });
    } catch (_) {
      if (!mounted || engine != _engine) return;
      setState(() => _saveState = _SaveState.failed);
    }
  }

  /// Quitter en cours de partie la termine d'abord, pour ne pas perdre le score.
  void _onQuit() {
    final playing = _engine.phase == BuoyHuntPhase.rowing ||
        _engine.phase == BuoyHuntPhase.levelSummary;
    if (playing && _engine.score > 0) {
      _engine.stop();
      _afterEngineUpdate();
      setState(() {});
    } else {
      _engine.stop();
      _lastPhase = _engine.phase;
      Navigator.of(context).pop();
    }
  }

  void _openLeaderboard() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const BuoyLeaderboardScreen()),
    );
  }

  String _objective(BuoyLevel level) {
    final i18n = ref.read(i18nProvider.notifier);
    return i18n.t(
      level.kind == BuoyLevelKind.power ? 'buoy_goal_power' : 'buoy_goal_cadence',
      {'target': level.target},
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final phase = _engine.phase;

    return PopScope(
      canPop: phase == BuoyHuntPhase.gameOver,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onQuit();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F141E),
        body: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: BuoyWaterPainter(
                      distance: _displayDistance,
                      buoys: _engine.buoys,
                      resolved: _resolved,
                      time: _time,
                      inZone: _engine.inZone,
                    ),
                  ),
                  SafeArea(child: _buildHud()),
                  if (phase == BuoyHuntPhase.levelSummary) _buildSummary(),
                  if (phase == BuoyHuntPhase.gameOver) _buildGameOver(),
                ],
              ),
            ),
            const VirtualRowerControlBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildHud() {
    final i18n = ref.read(i18nProvider.notifier);
    final level = _engine.level;
    final isPower = level.kind == BuoyLevelKind.power;
    final live = isPower ? '${_metrics.instantPower} W' : '${_metrics.strokeRate.round()} spm';
    final zoneColor = _engine.inZone ? AppColors.green : AppColors.red;
    final waiting = _engine.phase == BuoyHuntPhase.waitingFirstStroke;

    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                tooltip: i18n.t('buoy_quit'),
                onPressed: _onQuit,
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      '${i18n.t('buoy_level', {'n': level.number})} · ${_objective(level)}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      live,
                      style: TextStyle(color: zoneColor, fontSize: 34, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      waiting
                          ? i18n.t('buoy_start_hint')
                          : i18n.t(_engine.inZone ? 'buoy_in_zone' : 'buoy_out_zone'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: waiting ? Colors.white70 : zoneColor, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.emoji_events, color: AppColors.cyan),
                tooltip: i18n.t('buoy_leaderboard'),
                // Pas de changement d'écran en pleine partie.
                onPressed: waiting ? _openLeaderboard : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final state in _engine.buoys)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Icon(
                    state == BuoyState.pending ? Icons.circle_outlined : Icons.circle,
                    size: 13,
                    color: switch (state) {
                      BuoyState.caught => Colors.orange,
                      BuoyState.sunk => Colors.blueGrey,
                      BuoyState.pending => Colors.white54,
                    },
                  ),
                ),
              const SizedBox(width: 10),
              Text(
                i18n.t('buoy_score', {'score': _engine.score}),
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCard(List<Widget> children) {
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF1E2638),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    );
  }

  Widget _line(String text, {double size = 14, Color color = Colors.white70}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: color, fontSize: size, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _buildSummary() {
    final i18n = ref.read(i18nProvider.notifier);
    final caught = _engine.lastLevelCaught;
    final bonus = BuoyHuntEngine.bonusFor(caught);
    final next = BuoyLevel.forNumber(_engine.level.number + 1);

    return _buildCard([
      _line(i18n.t('buoy_level_done', {'n': _engine.level.number}), size: 20, color: Colors.white),
      _line(i18n.t('buoy_level_points', {'points': BuoyHuntEngine.pointsFor(caught)}),
          size: 30, color: AppColors.cyan),
      _line(i18n.t('buoy_level_caught', {'count': caught.length})),
      if (bonus > 0) _line(i18n.t('buoy_full_bonus', {'bonus': bonus}), color: Colors.orange),
      const Divider(color: Colors.white24),
      _line(i18n.t('buoy_next')),
      _line(_objective(next), size: 17, color: Colors.white),
      const SizedBox(height: 10),
      ElevatedButton(
        onPressed: _nextLevel,
        child: Text(i18n.t('buoy_continue', {'seconds': _secondsLeft})),
      ),
    ]);
  }

  Widget _buildGameOver() {
    final i18n = ref.read(i18nProvider.notifier);
    final result = _saveResult;

    return _buildCard([
      _line(i18n.t('buoy_game_over'), size: 20, color: Colors.white),
      _line(i18n.t('buoy_score', {'score': _engine.score}), size: 30, color: AppColors.cyan),
      _line(i18n.t('buoy_level', {'n': _engine.level.number})),
      if (_saveState == _SaveState.sending) const LinearProgressIndicator(),
      if (_saveState == _SaveState.practice) _line(i18n.t('buoy_practice'), color: Colors.orange),
      if (_saveState == _SaveState.failed) ...[
        _line(i18n.t('buoy_save_failed'), color: AppColors.red),
        TextButton(onPressed: _save, child: Text(i18n.t('buoy_retry'))),
      ],
      if (result != null) ...[
        if (result['isNewBest'] == true) _line(i18n.t('buoy_new_best'), color: Colors.orange),
        _line(i18n.t('buoy_best', {'score': result['bestScore']})),
        if (result['rank'] != null) _line(i18n.t('buoy_rank', {'rank': result['rank']})),
      ],
      const SizedBox(height: 10),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        children: [
          ElevatedButton(onPressed: _replay, child: Text(i18n.t('buoy_replay'))),
          OutlinedButton(onPressed: _openLeaderboard, child: Text(i18n.t('buoy_leaderboard'))),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(i18n.t('buoy_quit')),
          ),
        ],
      ),
    ]);
  }
}
