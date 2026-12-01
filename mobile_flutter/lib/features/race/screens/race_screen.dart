import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../ble/models/rowing_metrics.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/widgets/ble_scanner_sheet.dart';
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/race_session_state.dart';
import '../models/regatta_preferences.dart';
import '../widgets/false_start_overlay.dart';
import '../widgets/fullscreen_cockpit.dart';
import '../widgets/podium_finish_modal.dart';
import '../widgets/regatta_floating_leaderboard.dart';
import '../widgets/regatta_settings_sheet.dart';
import '../widgets/regatta_water_painter.dart';
import '../widgets/telemetry_hud_bar.dart';

/// Écran principal de la régate en temps réel.
/// Reflète la vue Régate Web : plan d'eau 2D, kayaks personnalisés, bots/concurrents,
/// classement flottant dépliable, suivi caméra, HUD paramétrable, bannière salon privé et podium.
class RaceScreen extends ConsumerStatefulWidget {
  final RaceEntryMode mode;
  final String roomId;
  final double targetDistance;

  const RaceScreen({
    super.key,
    this.mode = RaceEntryMode.publicRace,
    this.roomId = '',
    this.targetDistance = 2000.0,
  });

  @override
  ConsumerState<RaceScreen> createState() => _RaceScreenState();
}

class _RaceScreenState extends ConsumerState<RaceScreen> {
  late bool _isCockpitView;
  bool _showPodiumModal = false;
  bool _isLeaderboardOpen = false;
  bool _isPrivateBannerCollapsed = false;
  bool _isPinCopied = false;
  String? _followedUserId;

  bool get _isOffline => widget.mode == RaceEntryMode.offlineSolo;

  @override
  void initState() {
    super.initState();
    _isCockpitView = _isOffline;
    WakelockPlus.enable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(raceControllerProvider.notifier).startSession(
            mode: widget.mode,
            roomId: widget.roomId,
            targetDistance: widget.targetDistance,
          );
    });
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<bool> _onWillPop() async {
    if (_isOffline) {
      ref.read(raceControllerProvider.notifier).reset();
      return true;
    }

    final state = ref.read(raceControllerProvider);
    if (state.isSpectatorOnly ||
        state.phase == RacePhase.finished ||
        state.phase == RacePhase.abandoned ||
        state.phase == RacePhase.lobbyWaiting ||
        state.phase == RacePhase.idle) {
      ref.read(raceControllerProvider.notifier).reset();
      return true;
    }

    final shouldQuit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E2638),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'ABANDONNER LA COURSE ?',
          style: TextStyle(
            color: Colors.redAccent,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
          ),
        ),
        content: const Text(
          'Si vous quittez maintenant, la course sera enregistrée en DNF. Êtes-vous sûr de vouloir abandonner ?',
          style: TextStyle(color: Colors.white70, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('CONTINUER À RAMER', style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              ref.read(raceControllerProvider.notifier).abandonRace();
              Navigator.of(context).pop(true);
            },
            child: const Text('CONFIRMER ABANDON'),
          ),
        ],
      ),
    );

    return shouldQuit ?? false;
  }

  void _openSettingsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const RegattaSettingsSheet(),
    );
  }

  void _openCameraSelector(RaceSessionState state, String myUserId, bool isFr) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141A28),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const Text('🎥', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  Text(
                    isFr ? 'Suivre un kayak' : 'Follow a kayak',
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            ListTile(
              leading: const Icon(Icons.my_location, color: AppColors.cyan),
              title: Text(
                isFr ? 'Mon kayak (Focus)' : 'My kayak (Focus)',
                style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800),
              ),
              trailing: (_followedUserId == null || _followedUserId!.isEmpty || _followedUserId == myUserId)
                  ? const Icon(Icons.check, color: AppColors.cyan)
                  : null,
              onTap: () {
                setState(() => _followedUserId = null);
                Navigator.of(ctx).pop();
              },
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: state.racers.length,
                itemBuilder: (_, idx) {
                  final r = state.racers[idx];
                  final isSelected = _followedUserId == r.userId;
                  return ListTile(
                    dense: true,
                    leading: Text(r.isBot ? '🤖' : '🚣', style: const TextStyle(fontSize: 16)),
                    title: Text(
                      'L${r.lane} · ${r.name}',
                      style: TextStyle(
                        color: r.userId == myUserId ? AppColors.cyan : Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${r.dist}m · ${r.watts}W',
                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                    trailing: isSelected ? const Icon(Icons.check, color: AppColors.yellow) : null,
                    onTap: () {
                      setState(() => _followedUserId = r.userId);
                      Navigator.of(ctx).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _copyPin(String pin) async {
    if (pin.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: pin));
    if (!mounted) return;
    setState(() => _isPinCopied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _isPinCopied = false);
    });
  }

  String _formatMinSec(int seconds) {
    if (seconds <= 0) return '0m 00s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m}m ${s.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final sessionState = ref.watch(raceControllerProvider);
    final authState = ref.watch(authControllerProvider);
    final regattaPrefs = ref.watch(regattaPreferencesProvider);
    final bleStatus = ref.watch(bleConnectionStatusProvider).valueOrNull ?? BleConnectionStatus.disconnected;
    final isFr = ref.watch(i18nProvider) == 'fr';

    final myUserId = sessionState.myUserId.isNotEmpty
        ? sessionState.myUserId
        : (authState.value?.id ?? 'usr_me');
    final myKayak = authState.value?.kayakCustomization ?? const KayakCustomization();

    if (!_isOffline && (sessionState.isFinished || sessionState.isDnf) && !_showPodiumModal) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(raceControllerProvider.notifier).fetchFullLeaderboard();
        if (mounted) setState(() => _showPodiumModal = true);
      });
    }

    if (_isOffline) {
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            ref.read(raceControllerProvider.notifier).reset();
          }
        },
        child: Scaffold(
          backgroundColor: const Color(0xFF0F141E),
          body: FullscreenCockpitView(
            metrics: sessionState.myMetrics,
            raceState: sessionState,
            onToggleRegatta: () {},
            onResetOffline: () {
              ref.read(raceControllerProvider.notifier).resetOfflineSession();
            },
            onStopOffline: () {
              ref.read(raceControllerProvider.notifier).reset();
              Navigator.of(context).pop();
            },
          ),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final allow = await _onWillPop();
        if (allow && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F141E),
        body: Stack(
          children: [
            Column(
              children: [
                // 1. Barre Supérieure
                _buildTopBar(sessionState, isFr),

                // 2. Barre d'action rapide Régate (Classement, Caméra, Réglages, BLE, Organisateur, Chrono)
                if (!_isCockpitView)
                  _buildQuickNavBar(
                    sessionState,
                    myUserId,
                    regattaPrefs,
                    bleStatus,
                    isFr,
                  ),

                // 3. Bannière Salon Privé (PIN copiable + compte à rebours)
                if (!_isCockpitView &&
                    sessionState.isPrivateSalon &&
                    !sessionState.isRacing &&
                    !sessionState.isFinished)
                  _buildPrivateRoomBanner(sessionState, isFr),

                // 4. Bannière Spectateur pré-inscrit (course publique déjà en cours)
                if (!_isCockpitView && sessionState.isSpectatorOnly)
                  _buildSpectatorBanner(sessionState),

                // 5. Zone centrale : Plan d'eau 2D ou Cockpit
                Expanded(
                  child: _isCockpitView
                      ? FullscreenCockpitView(
                          metrics: sessionState.myMetrics,
                          raceState: sessionState,
                          onToggleRegatta: () {
                            setState(() => _isCockpitView = false);
                          },
                        )
                      : Stack(
                          children: [
                            Container(
                              color: const Color(0xFF0B1422),
                              child: RegattaWaterView(
                                racers: sessionState.racers,
                                targetDistance: sessionState.targetDistance,
                                myUserId: myUserId,
                                zoomLevel: regattaPrefs.zoomLevel,
                                myKayakCustomization: myKayak,
                                regattaPreferences: regattaPrefs,
                                followedUserId: _followedUserId,
                                onFollowedUserChanged: (uid) {
                                  setState(() {
                                    _followedUserId = uid.isEmpty ? null : uid;
                                  });
                                },
                                onZoomChanged: (z) {
                                  ref.read(regattaPreferencesProvider.notifier).setZoomLevel(z);
                                },
                              ),
                            ),
                            if (_isLeaderboardOpen)
                              RegattaFloatingLeaderboard(
                                racers: sessionState.racers,
                                myUserId: myUserId,
                                followedUserId: _followedUserId ?? myUserId,
                                isFr: isFr,
                                onSelectRacer: (uid) {
                                  setState(() => _followedUserId = uid);
                                },
                                onClose: () {
                                  setState(() => _isLeaderboardOpen = false);
                                },
                              ),
                          ],
                        ),
                ),

                // 6. Bandeau HUD paramétrable sous le plan d'eau
                TelemetryHudBar(
                  metrics: sessionState.myMetrics,
                  raceState: sessionState,
                  onToggleCockpit: () {
                    setState(() => _isCockpitView = !_isCockpitView);
                  },
                  onOpenSettings: _openSettingsSheet,
                ),
              ],
            ),

            // Alerte Anti-triche (Faux départ)
            FalseStartOverlay(
              isCountingDownWarning: sessionState.isFalseStartWarningActive,
              isStartBlockedWarning: sessionState.isFalseStartPenaltyLocked,
              countdownSeconds: sessionState.countdownSeconds,
            ),

            // Modal Podium & Classement complet
            if (_showPodiumModal)
              PodiumFinishModal(
                sessionState: sessionState,
                onQuit: () {
                  ref.read(raceControllerProvider.notifier).reset();
                  Navigator.of(context).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(RaceSessionState state, bool isFr) {
    String statusLabel = isFr ? 'ATTENTE JOUEURS' : 'WAITING';
    Color statusColor = Colors.orangeAccent;

    switch (state.phase) {
      case RacePhase.idle:
      case RacePhase.lobbyWaiting:
        if (state.isSpectatorOnly) {
          statusLabel = isFr ? 'PRÉ-INSCRIT' : 'PRE-REGISTERED';
          statusColor = Colors.amberAccent;
        } else {
          statusLabel = state.isBleRowerReady
              ? (isFr ? 'PRÊT (READY)' : 'READY')
              : (isFr ? 'EN ATTENTE' : 'WAITING');
          statusColor = state.isBleRowerReady ? Colors.greenAccent : Colors.orangeAccent;
        }
        break;
      case RacePhase.countdown15s:
        statusLabel = '${isFr ? "DÉPART" : "START"} ${state.countdownSeconds}s';
        statusColor = Colors.redAccent;
        break;
      case RacePhase.racing:
      case RacePhase.solo:
        statusLabel = state.isSpectatorOnly
            ? (isFr ? 'SPECTATEUR' : 'SPECTATING')
            : (isFr ? 'EN COURSE' : 'RACING');
        statusColor = Colors.cyanAccent;
        break;
      case RacePhase.finished:
        statusLabel = state.isRaceStoppedByOrganizer
            ? (isFr ? 'ARRÊTÉE' : 'STOPPED')
            : (isFr ? 'TERMINÉ' : 'FINISHED');
        statusColor = Colors.amberAccent;
        break;
      case RacePhase.abandoned:
        statusLabel = isFr ? 'ABANDONNÉ' : 'DNF';
        statusColor = Colors.redAccent;
        break;
    }

    return Container(
      color: const Color(0xFF141A28),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white70),
              tooltip: isFr ? 'Quitter la course' : 'Leave race',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                final allow = await _onWillPop();
                if (allow && mounted) {
                  Navigator.of(context).pop();
                }
              },
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.roomId.isNotEmpty
                              ? 'SALON #${widget.roomId}'
                              : (state.raceId.isNotEmpty ? 'COURSE #${state.raceId}' : 'RÉGATE'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 13,
                            letterSpacing: 0.8,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: statusColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: statusColor, width: 0.8),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.w800,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${isFr ? "OBJECTIF" : "GOAL"} : ${state.targetDistance > 0 ? state.targetDistance : widget.targetDistance.toInt()}m · L${state.myAssignedLane}',
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(
                _isCockpitView ? Icons.water_outlined : Icons.speed,
                color: Colors.cyanAccent,
              ),
              tooltip: _isCockpitView ? 'Vue Régate' : 'Vue Cockpit',
              onPressed: () {
                setState(() => _isCockpitView = !_isCockpitView);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickNavBar(
    RaceSessionState state,
    String myUserId,
    RegattaPreferences prefs,
    BleConnectionStatus bleStatus,
    bool isFr,
  ) {
    LiveRacerMetric? followedRacer;
    if (_followedUserId != null && _followedUserId!.isNotEmpty) {
      for (final r in state.racers) {
        if (r.userId == _followedUserId) {
          followedRacer = r;
          break;
        }
      }
    }

    final timerText = state.isRacing
        ? '${isFr ? "Fin" : "End"} ${_formatMinSec(state.gameRemainingSeconds)}'
        : (state.countdownSeconds > 0
            ? '${isFr ? "Départ" : "Start"} ${_formatMinSec(state.countdownSeconds)}'
            : '');

    return Container(
      color: const Color(0xFF0E1525),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _QuickActionChip(
              icon: '🏆',
              label: '${isFr ? "Classement" : "Ranking"} (${state.racers.length})',
              active: _isLeaderboardOpen,
              onTap: () => setState(() => _isLeaderboardOpen = !_isLeaderboardOpen),
            ),
            const SizedBox(width: 6),
            _QuickActionChip(
              icon: '🎥',
              label: followedRacer != null
                  ? followedRacer.name
                  : (isFr ? 'Mon kayak' : 'My kayak'),
              active: followedRacer != null && followedRacer.userId != myUserId,
              onTap: () => _openCameraSelector(state, myUserId, isFr),
            ),
            const SizedBox(width: 6),
            _QuickActionChip(
              icon: '⚙️',
              label: '${isFr ? "Données" : "Data"} (${prefs.selectedMetrics.length})',
              active: false,
              onTap: _openSettingsSheet,
            ),
            if (bleStatus != BleConnectionStatus.connected) ...[
              const SizedBox(width: 6),
              _QuickActionChip(
                icon: '📡',
                label: isFr ? 'Connecter Rameur' : 'Connect Rower',
                active: true,
                accentColor: AppColors.orange,
                onTap: () => BleScannerSheet.show(context),
              ),
            ],
            if (state.isPrivateSalon && state.isOrganizer) ...[
              const SizedBox(width: 6),
              if (state.isRacing)
                _QuickActionChip(
                  icon: '🛑',
                  label: isFr ? 'Arrêter' : 'Stop',
                  active: true,
                  accentColor: AppColors.red,
                  onTap: () => ref.read(raceControllerProvider.notifier).stopActiveRace(),
                )
              else
                _QuickActionChip(
                  icon: '🚀',
                  label: isFr ? 'Démarrer' : 'Start',
                  active: true,
                  accentColor: AppColors.green,
                  onTap: () => ref.read(raceControllerProvider.notifier).startPrivateRace(),
                ),
            ],
            if (timerText.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF14213B),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: state.isRacing ? AppColors.cyan.withOpacity(0.5) : Colors.white24,
                  ),
                ),
                child: Text(
                  '⏱️ $timerText',
                  style: TextStyle(
                    color: state.isRacing ? AppColors.cyan : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrivateRoomBanner(RaceSessionState state, bool isFr) {
    final pin = state.privateRoomPin.isNotEmpty ? state.privateRoomPin : state.privateRoomCode;
    return Container(
      color: const Color(0xFF132038),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Text('🔒', style: TextStyle(fontSize: 13)),
          const SizedBox(width: 6),
          if (pin.isNotEmpty)
            InkWell(
              onTap: () => _copyPin(pin),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B2E4E),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.cyan.withOpacity(0.45)),
                ),
                child: Text(
                  _isPinCopied ? '✓ PIN copié' : '🔑 PIN : $pin',
                  style: const TextStyle(
                    color: AppColors.cyan,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          const SizedBox(width: 8),
          if (!_isPrivateBannerCollapsed)
            Expanded(
              child: Text(
                state.waitingStatusMessage,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
            )
          else
            const Spacer(),
          InkWell(
            onTap: () => setState(() => _isPrivateBannerCollapsed = !_isPrivateBannerCollapsed),
            child: Text(
              _isPrivateBannerCollapsed ? '▼' : '▲',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpectatorBanner(RaceSessionState state) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF281D0A),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.visibility, color: AppColors.yellow, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              state.waitingStatusMessage,
              style: const TextStyle(
                color: AppColors.yellow,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  final String icon;
  final String label;
  final bool active;
  final Color accentColor;
  final VoidCallback onTap;

  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.active,
    this.accentColor = AppColors.cyan,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? accentColor.withOpacity(0.18) : const Color(0xFF141E33),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active ? accentColor : Colors.white24,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(icon, style: const TextStyle(fontSize: 12)),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: active ? accentColor : Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
