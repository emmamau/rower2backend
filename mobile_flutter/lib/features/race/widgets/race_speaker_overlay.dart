import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/race_session_state.dart';
import 'race_speaker_engine.dart';

/// Popup central du mode Speaker / Commentateur (vue 3D uniquement).
/// Affiche les événements majeurs de la course pendant >= 3 s avec 2 s de pause
/// entre deux annonces et sélectionne automatiquement l'événement le plus important.
class RaceSpeakerOverlay extends ConsumerStatefulWidget {
  final RaceSessionState sessionState;
  final String myUserId;
  final bool enabled;

  const RaceSpeakerOverlay({
    super.key,
    required this.sessionState,
    required this.myUserId,
    required this.enabled,
  });

  @override
  ConsumerState<RaceSpeakerOverlay> createState() => _RaceSpeakerOverlayState();
}

class _RaceSpeakerOverlayState extends ConsumerState<RaceSpeakerOverlay> {
  final RaceSpeakerEngine _engine = RaceSpeakerEngine();
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _syncEngine(ingestSnapshot: true);
    _startOrStopTimer();
  }

  @override
  void didUpdateWidget(covariant RaceSpeakerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _engine.reset();
      _tickTimer?.cancel();
      _tickTimer = null;
      return;
    }
    _syncEngine(ingestSnapshot: true);
    _startOrStopTimer();
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  void _startOrStopTimer() {
    if (!widget.enabled || widget.sessionState.phase != RacePhase.racing) {
      _tickTimer?.cancel();
      _tickTimer = null;
      return;
    }
    _tickTimer ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (_engine.tick(nowMs)) {
        setState(() {});
      }
    });
  }

  void _syncEngine({required bool ingestSnapshot}) {
    if (!widget.enabled) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (ingestSnapshot) {
      _engine.ingest(
        session: widget.sessionState,
        myUserId: widget.myUserId,
        nowMs: nowMs,
      );
    } else {
      _engine.tick(nowMs);
    }
  }

  Color _accentColorFor(SpeakerEventTone tone) {
    switch (tone) {
      case SpeakerEventTone.gold:
        return AppColors.yellow;
      case SpeakerEventTone.cyan:
        return AppColors.cyan;
      case SpeakerEventTone.green:
        return AppColors.green;
      case SpeakerEventTone.orange:
        return AppColors.orange;
      case SpeakerEventTone.red:
        return AppColors.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.sessionState.phase != RacePhase.racing) {
      return const SizedBox.shrink();
    }
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final event = _engine.currentEvent;

    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutBack,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.92, end: 1.0).animate(animation),
                    child: child,
                  ),
                );
              },
              child: event == null
                  ? const SizedBox.shrink(key: ValueKey('speaker_empty'))
                  : _buildBanner(event, i18n),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBanner(SpeakerEvent event, I18nNotifier i18n) {
    final accent = _accentColorFor(event.tone);
    final message = i18n.t(event.i18nKey, event.params);

    return Container(
      key: ValueKey('speaker_${event.type.name}_${event.createdAtMs}'),
      constraints: const BoxConstraints(maxWidth: 390),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xE8071122),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withOpacity(0.85), width: 1.6),
        boxShadow: [
          BoxShadow(
            color: accent.withOpacity(0.28),
            blurRadius: 18,
            spreadRadius: 1,
          ),
          BoxShadow(
            color: Colors.black.withOpacity(0.6),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.withOpacity(0.18),
              shape: BoxShape.circle,
              border: Border.all(color: accent.withOpacity(0.65), width: 1.2),
            ),
            child: Text(event.icon, style: const TextStyle(fontSize: 17)),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.record_voice_over, size: 11, color: accent),
                    const SizedBox(width: 4),
                    Text(
                      i18n.t('race_speaker_badge'),
                      style: TextStyle(
                        color: accent,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    height: 1.22,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
