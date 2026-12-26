import 'package:flutter/material.dart';
import '../../../core/localization/i18n_service.dart';
import '../models/race_session_state.dart';

/// Modes possibles de la modale « Quitter le salon ? » pour un salon privé / duel.
enum PrivateRoomExitMode {
  /// Course non démarrée (phase d'attente / lobby) : 3 options dont sortie temporaire.
  waitingLobby,

  /// Course démarrée (décompte 15s inclus ou EN COURS) : sortie temporaire strictement masquée.
  raceStarted,

  /// Utilisateur déjà abandonné (DNF) : sortie temporaire strictement masquée.
  abandonedDnf,
}

/// Action choisie par l'utilisateur dans la modale « Quitter le salon ? ».
enum PrivateRoomExitAction {
  stay,
  temporaryExit,
  abandonAndDelete,
  quitDnf,
}

/// Indique si le joueur local est considéré comme abandonné (DNF) dans l'état courant.
bool isPlayerAbandonedInState(RaceSessionState state) {
  if (state.isDnf) return true;
  final normalizedUid = state.myUserId.trim().toLowerCase();
  if (normalizedUid.isEmpty) return false;
  return state.racers.any(
    (r) => r.userId.trim().toLowerCase() == normalizedUid && r.isAbandoned,
  );
}

/// Indique si le joueur local a terminé proprement la course (non DNF).
bool isPlayerFinishedCleanlyInState(RaceSessionState state) {
  if (isPlayerAbandonedInState(state)) return false;
  if (state.phase == RacePhase.finished || state.isFinished) return true;
  final normalizedUid = state.myUserId.trim().toLowerCase();
  if (normalizedUid.isEmpty) return false;
  return state.racers.any(
    (r) =>
        r.userId.trim().toLowerCase() == normalizedUid &&
        (r.isFinished ||
            (state.targetDistance > 0 &&
                r.exactDist >= state.targetDistance &&
                !r.isAbandoned)),
  );
}

/// Indique si la course est démarrée ou en décompte obligatoire de 15 secondes.
bool isRaceStartedOrCountdown(RaceSessionState state) {
  return state.phase == RacePhase.racing ||
      state.phase == RacePhase.countdown15s ||
      state.phase == RacePhase.solo;
}

/// Résout le mode de la modale « Quitter le salon ? » en fonction de l'état de course.
PrivateRoomExitMode resolvePrivateRoomExitMode(RaceSessionState state) {
  if (isPlayerAbandonedInState(state)) {
    return PrivateRoomExitMode.abandonedDnf;
  }
  if (isRaceStartedOrCountdown(state)) {
    return PrivateRoomExitMode.raceStarted;
  }
  return PrivateRoomExitMode.waitingLobby;
}

/// Affiche la modale « Quitter le salon ? » adaptée au mode courant.
/// Le bouton « Sortir temporairement » n'est affiché QUE dans [PrivateRoomExitMode.waitingLobby].
Future<PrivateRoomExitAction?> showPrivateRoomExitDialog({
  required BuildContext context,
  required I18nNotifier i18n,
  required PrivateRoomExitMode mode,
}) {
  final String messageKey;
  switch (mode) {
    case PrivateRoomExitMode.waitingLobby:
      messageKey = 'room_exit_choice_msg';
      break;
    case PrivateRoomExitMode.raceStarted:
      messageKey = 'room_exit_choice_running_msg';
      break;
    case PrivateRoomExitMode.abandonedDnf:
      messageKey = 'room_exit_choice_dnf_msg';
      break;
  }

  return showDialog<PrivateRoomExitAction>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E2638),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        i18n.t('room_exit_choice_title'),
        style: const TextStyle(
          color: Colors.amberAccent,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
        ),
      ),
      content: Text(
        i18n.t(messageKey),
        style: const TextStyle(color: Colors.white70, fontSize: 14),
      ),
      actionsAlignment: MainAxisAlignment.end,
      actions: [
        TextButton(
          key: const Key('room_exit_stay_btn'),
          onPressed: () => Navigator.of(ctx).pop(PrivateRoomExitAction.stay),
          child: Text(
            i18n.t('room_exit_stay_btn'),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
        if (mode == PrivateRoomExitMode.waitingLobby)
          OutlinedButton(
            key: const Key('room_exit_temp_btn'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.cyanAccent,
              side: const BorderSide(color: Colors.cyanAccent),
            ),
            onPressed: () =>
                Navigator.of(ctx).pop(PrivateRoomExitAction.temporaryExit),
            child: Text(i18n.t('room_exit_temp_btn')),
          ),
        ElevatedButton(
          key: Key(
            mode == PrivateRoomExitMode.abandonedDnf
                ? 'room_exit_quit_permanently_btn'
                : 'room_exit_abandon_delete_btn',
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.redAccent,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(ctx).pop(
            mode == PrivateRoomExitMode.abandonedDnf
                ? PrivateRoomExitAction.quitDnf
                : PrivateRoomExitAction.abandonAndDelete,
          ),
          child: Text(
            i18n.t(
              mode == PrivateRoomExitMode.abandonedDnf
                  ? 'room_exit_quit_permanently_btn'
                  : 'room_exit_abandon_delete_btn',
            ),
          ),
        ),
      ],
    ),
  );
}
