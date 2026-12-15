import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../models/race_session_state.dart';

/// Encart central affiché dans un salon privé avant le départ (hors mode 1er coup de rame).
/// Affiche :
/// - le délai restant avant la course programmée ou un message « En attente du départ »
/// - le nombre de joueurs engagés (et bots éventuels)
/// - le bouton « Démarrer la course » pour l'organisateur (déverrouillé 5 min avant si programmée)
/// - le décompte 15s..4s dès que le départ est donné (avant la bascule vers 3-2-1-GO!)
class PrivateRoomWaitingOverlay extends ConsumerStatefulWidget {
  final RaceSessionState sessionState;
  final VoidCallback onStartRace;
  final VoidCallback? onGoToWaterLine;

  const PrivateRoomWaitingOverlay({
    super.key,
    required this.sessionState,
    required this.onStartRace,
    this.onGoToWaterLine,
  });

  @override
  ConsumerState<PrivateRoomWaitingOverlay> createState() =>
      _PrivateRoomWaitingOverlayState();
}

class _PrivateRoomWaitingOverlayState
    extends ConsumerState<PrivateRoomWaitingOverlay> {
  Timer? _ticker;
  DateTime _now = DateTime.now();
  bool _pinCopied = false;

  Future<void> _copyPin(String pin) async {
    if (pin.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: pin));
    if (!mounted) return;
    setState(() => _pinCopied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _pinCopied = false);
    });
  }

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant PrivateRoomWaitingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionState.scheduledStartTime !=
            widget.sessionState.scheduledStartTime ||
        oldWidget.sessionState.phase != widget.sessionState.phase) {
      _now = DateTime.now();
      _syncTicker();
    }
  }

  void _syncTicker() {
    final hasSchedule =
        (widget.sessionState.scheduledStartTime ?? '').trim().isNotEmpty;
    final needsTicker =
        hasSchedule && widget.sessionState.phase == RacePhase.lobbyWaiting;
    if (needsTicker && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() => _now = DateTime.now());
        }
      });
    } else if (!needsTicker && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  DateTime? _parseScheduledTime() {
    final raw = widget.sessionState.scheduledStartTime?.trim();
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw)?.toLocal();
  }

  String _formatCountdownDuration(Duration diff, String dayUnit) {
    final totalSec = diff.inSeconds;
    if (totalSec <= 0) return '00:00';
    final days = totalSec ~/ 86400;
    final hours = (totalSec % 86400) ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    if (days > 0) {
      return '$days$dayUnit ${hours.toString().padLeft(2, '0')}h ${mins.toString().padLeft(2, '0')}m';
    }
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}h ${mins.toString().padLeft(2, '0')}m ${secs.toString().padLeft(2, '0')}s';
    }
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  String _formatScheduledDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$d/$mo · $h:$mi';
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final state = widget.sessionState;
    final garminState = ref.watch(garminPairingProvider);
    final pin = state.privateRoomPin.isNotEmpty
        ? state.privateRoomPin
        : state.privateRoomCode;
    final isGarminMode =
        garminState.isPaired || state.activeTelemetrySource == 'garmin';

    final isPreCountdown =
        state.phase == RacePhase.countdown15s && state.countdownSeconds >= 4;
    final scheduledDt = _parseScheduledTime();
    final remaining = scheduledDt?.difference(_now);
    final hasFutureSchedule =
        remaining != null && remaining.inSeconds > 0;

    final racers = state.racers;
    final botsCount = racers.where((r) => r.isBot).length;
    final engagedCount = racers.isNotEmpty
        ? racers.length
        : (state.totalRacers > 0 ? state.totalRacers : 1);

    final isDuel1v1 = state.gameMode == 'duel_1v1';
    final isLockedBySchedule = !isDuel1v1 &&
        remaining != null &&
        remaining > const Duration(minutes: 5);

    final playersLabel = state.maxParticipants > 0
        ? i18n.t('race_wait_players_max', {
            'count': engagedCount,
            'max': state.maxParticipants,
          })
        : i18n.t('race_wait_players_count', {'count': engagedCount});

    final botsSuffix = botsCount > 0
        ? ' · ${i18n.t('race_wait_bots_included', {'count': botsCount})}'
        : '';

    final borderColor = isPreCountdown
        ? AppColors.orange.withOpacity(0.8)
        : AppColors.cyan.withOpacity(0.5);

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
            decoration: BoxDecoration(
              color: const Color(0xFF0A1324).withOpacity(0.86),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: borderColor, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.55),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: (isPreCountdown ? AppColors.orange : AppColors.cyan)
                      .withOpacity(0.16),
                  blurRadius: 20,
                ),
              ],
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Badge supérieur
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: (isPreCountdown ? AppColors.orange : AppColors.cyan)
                        .withOpacity(0.16),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: (isPreCountdown ? AppColors.orange : AppColors.cyan)
                          .withOpacity(0.5),
                    ),
                  ),
                  child: Text(
                    isPreCountdown
                        ? '⏱️ ${i18n.t('race_screen_starting_soon')}'
                        : (hasFutureSchedule
                            ? '📅 ${i18n.t('race_wait_scheduled_badge')}'
                            : '🔒 ${i18n.t('race_wait_private_badge')}'),
                    style: TextStyle(
                      color: isPreCountdown ? AppColors.orange : AppColors.cyan,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Zone centrale : Décompte 15..4s OU Délai programmé OU En attente
                if (isPreCountdown) ...[
                  Text(
                    '${state.countdownSeconds}',
                    style: const TextStyle(
                      color: AppColors.yellow,
                      fontSize: 56,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      fontFamily: 'monospace',
                      shadows: [
                        Shadow(color: Colors.black87, blurRadius: 10),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    i18n.t('race_wait_dont_row'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ] else if (hasFutureSchedule) ...[
                  Text(
                    i18n.t('race_wait_starts_in'),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _formatCountdownDuration(remaining, i18n.t('race_unit_day_short')),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 40,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _formatScheduledDateTime(scheduledDt!),
                    style: const TextStyle(
                      color: AppColors.cyan,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ] else ...[
                  Text(
                    i18n.t('race_wait_waiting_start'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    state.isOrganizer
                        ? i18n.t('race_wait_organizer_hint')
                        : i18n.t('race_wait_host_soon'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],

                const SizedBox(height: 12),

                if (!isPreCountdown && pin.isNotEmpty) ...[
                  InkWell(
                    onTap: () => _copyPin(pin),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isGarminMode
                            ? AppColors.cyan.withOpacity(0.14)
                            : Colors.white.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isGarminMode
                              ? AppColors.cyan.withOpacity(0.65)
                              : AppColors.cyan.withOpacity(0.35),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isGarminMode && state.isWatchConnectedInRoom) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: Color(0xFF4ADE80),
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    i18n.t('garmin_pin_connected_label'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFF4ADE80),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                          ] else if (isGarminMode) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.watch_rounded,
                                  color: AppColors.cyan,
                                  size: 15,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    garminState.isPaired
                                        ? i18n
                                            .t('race_private_garmin_auto_hint')
                                            .replaceAll('{pin}', pin)
                                        : i18n.t('race_private_garmin_pin_hint'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                          ],
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _pinCopied ? i18n.t('race_pin_copied_upper') : i18n.t('race_pin_label_with_key', {'pin': pin}),
                                style: const TextStyle(
                                  color: AppColors.cyan,
                                  fontFamily: 'monospace',
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2.0,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                _pinCopied ? Icons.check : Icons.copy_rounded,
                                color: AppColors.cyan.withOpacity(0.85),
                                size: 15,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],

                // Nombre de joueurs engagés
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('👥', style: TextStyle(fontSize: 14)),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '$playersLabel$botsSuffix',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),

                // Bouton Démarrer pour l'organisateur (en phase d'attente)
                if (!isPreCountdown && state.isOrganizer) ...[
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: (state.isStartingPrivateRace ||
                              isLockedBySchedule)
                          ? null
                          : widget.onStartRace,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.green,
                        disabledBackgroundColor: Colors.white12,
                        foregroundColor: Colors.black,
                        disabledForegroundColor: Colors.white38,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: state.isStartingPrivateRace
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black54,
                              ),
                            )
                          : const Icon(Icons.rocket_launch_rounded, size: 18),
                      label: Text(
                        i18n.t('race_wait_start_now_btn'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13.5,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ),
                  if (isLockedBySchedule) ...[
                    const SizedBox(height: 6),
                    Text(
                      '🔒 ${i18n.t('race_wait_locked_5min')}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],

                // Bouton discret d'accès anticipé à la ligne d'eau (en attente uniquement)
                if (!isPreCountdown && widget.onGoToWaterLine != null) ...[
                  const SizedBox(height: 8),
                  Tooltip(
                    message: i18n.t('race_wait_go_to_water_line_tip'),
                    child: TextButton.icon(
                      onPressed: widget.onGoToWaterLine,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                              color: Colors.white.withOpacity(0.18)),
                        ),
                      ),
                      icon: const Icon(Icons.rowing_rounded, size: 15),
                      label: Text(
                        i18n.t('race_wait_go_to_water_line_btn'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}
