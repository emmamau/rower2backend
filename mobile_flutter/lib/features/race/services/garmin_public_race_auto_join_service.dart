import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/deep_link_service.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../controllers/race_controller.dart';
import '../models/race_session_state.dart';
import '../screens/race_screen.dart';

/// Détermine si un événement WebSocket `race:public_participant_joined`
/// correspond à l'utilisateur ou à la montre Garmin appairée sur ce terminal.
bool matchesCurrentUserForPublicJoin({
  required Map<String, dynamic> event,
  String? storedDeviceToken,
  String? storedUserId,
  String? authUserId,
  String? authLogin,
  String? raceMyUserId,
}) {
  final evToken = (event['deviceToken'] ?? '').toString().trim();
  final evUserId = (event['userId'] ?? '').toString().trim().toLowerCase();

  final localToken = (storedDeviceToken ?? '').trim();
  if (localToken.isNotEmpty && evToken.isNotEmpty && localToken == evToken) {
    return true;
  }

  if (evUserId.isEmpty) return false;

  final candidates = <String>[
    (authUserId ?? '').trim().toLowerCase(),
    (authLogin ?? '').trim().toLowerCase(),
    (storedUserId ?? '').trim().toLowerCase(),
    (raceMyUserId ?? '').trim().toLowerCase(),
  ];

  return candidates.any((c) => c.isNotEmpty && c == evUserId);
}

/// Détermine si la bascule automatique vers le salon public doit être bloquée
/// selon l'état de course courant (protection des courses en cours et idempotence).
bool shouldBlockPublicAutoJoin({
  required RaceSessionState currentState,
  required String incomingRaceId,
}) {
  // Ne jamais interrompre une course déjà en cours (privée ou publique)
  if (currentState.phase == RacePhase.racing) {
    return true;
  }

  final normIncoming = incomingRaceId.trim().toLowerCase();
  final normCurrent = currentState.raceId.trim().toLowerCase();

  // Ne pas interrompre un compte à rebours 15s déjà engagé sur un autre salon
  if (currentState.phase == RacePhase.countdown15s &&
      normCurrent.isNotEmpty &&
      normIncoming.isNotEmpty &&
      normCurrent != normIncoming) {
    return true;
  }

  // Idempotence : déjà présent dans ce même salon public actif
  final alreadyInSameActivePublicRace = !currentState.isPrivateSalon &&
      normCurrent.isNotEmpty &&
      normIncoming.isNotEmpty &&
      normCurrent == normIncoming &&
      currentState.phase != RacePhase.idle &&
      currentState.phase != RacePhase.finished &&
      currentState.phase != RacePhase.abandoned;

  if (alreadyInSameActivePublicRace) {
    return true;
  }

  return false;
}

final garminPublicRaceAutoJoinProvider =
    Provider<GarminPublicRaceAutoJoinService>((ref) {
  final service = GarminPublicRaceAutoJoinService(ref);
  ref.onDispose(service.dispose);
  return service;
});

/// Écouteur global des événements `race:public_participant_joined`.
/// Dès que la montre Garmin associée rejoint ou sélectionne un salon public,
/// engage automatiquement le kayak (ou pré-inscrit en spectateur si `wait_next`)
/// et bascule la navigation vers l'écran du salon public depuis n'importe quel écran.
class GarminPublicRaceAutoJoinService {
  final Ref _ref;
  StreamSubscription<Map<String, dynamic>>? _sub;
  ProviderSubscription<RaceSessionState>? _raceStateSub;
  ProviderSubscription<AsyncValue<UserProfile?>>? _authSub;

  bool _inFlight = false;
  String? _lastHandledKey;
  final Set<String> _manuallyLeftRaceIds = <String>{};
  bool _disposed = false;

  /// Enregistre qu'un utilisateur a quitté volontairement une course publique
  /// afin d'empêcher tout ré-engagement automatique Garmin sur cette même manche.
  void markPublicRaceManuallyLeft(String raceId) {
    final norm = raceId.trim().toLowerCase();
    if (norm.isNotEmpty) {
      _manuallyLeftRaceIds.add(norm);
    }
  }

  /// Autorise à nouveau l'engagement automatique sur une course publique
  /// (par exemple lorsque l'utilisateur la rejoint volontairement).
  void clearManuallyLeftPublicRace([String? raceId]) {
    if (raceId == null || raceId.trim().isEmpty) {
      _manuallyLeftRaceIds.clear();
      return;
    }
    _manuallyLeftRaceIds.remove(raceId.trim().toLowerCase());
  }

  @visibleForTesting
  bool isRaceManuallyLeft(String raceId) {
    return _manuallyLeftRaceIds.contains(raceId.trim().toLowerCase());
  }

  GarminPublicRaceAutoJoinService(this._ref) {
    _init();
  }

  void _init() {
    final socket = _ref.read(realtimeSocketServiceProvider);
    final authUser = _ref.read(authControllerProvider).whenOrNull(data: (u) => u);
    unawaited(socket.connect(userId: authUser?.id));

    _sub = socket.publicParticipantJoinedStream.listen(
      (data) => unawaited(handlePublicParticipantJoined(data)),
    );

    // Si l'utilisateur réinitialise l'état de course ou termine/abandonne,
    // autoriser immédiatement une nouvelle entrée automatique en course publique.
    _raceStateSub = _ref.listen<RaceSessionState>(
      raceControllerProvider,
      (prev, next) {
        final resetToIdle = next.phase == RacePhase.idle && next.raceId.isEmpty;
        final ended = next.phase == RacePhase.finished ||
            next.phase == RacePhase.abandoned;
        if (resetToIdle || ended) {
          _lastHandledKey = null;
        }
      },
    );

    // Mettre à jour l'identification socket dès la connexion/changement de compte.
    _authSub = _ref.listen<AsyncValue<UserProfile?>>(
      authControllerProvider,
      (_, next) {
        final uid = next.whenOrNull(data: (u) => u)?.id;
        if (uid != null && uid.isNotEmpty) {
          unawaited(socket.connect(userId: uid));
        }
      },
    );
  }

  @visibleForTesting
  Future<bool> handlePublicParticipantJoined(
    Map<String, dynamic> data, {
    NavigatorState? navigatorOverride,
  }) async {
    if (_disposed || _inFlight) return false;

    final evRaceId = (data['raceId'] ?? '').toString().trim();
    if (evRaceId.isEmpty) return false;

    if (_manuallyLeftRaceIds.contains(evRaceId.toLowerCase())) {
      return false;
    }

    final evAction = (data['action'] ?? 'join').toString().trim().toLowerCase();
    // Ne jamais engager automatiquement sur une pré-inscription (wait_next)
    // ou lors de la consommation automatique de la file d'attente serveur.
    if (evAction != 'join' || data['fromPendingQueue'] == true) {
      return false;
    }
    final eventKey = '${evRaceId.toLowerCase()}|$evAction';

    final user = _ref.read(authControllerProvider).whenOrNull(data: (u) => u);
    final storage = _ref.read(secureStorageServiceProvider);
    final storedToken = await storage.getDeviceToken();
    final storedUserId = await storage.getUserId();
    if (_disposed) return false;

    final evToken = (data['deviceToken'] ?? '').toString().trim();
    final localToken = (storedToken ?? '').trim();
    // Exiger une correspondance explicite sur le deviceToken de la montre appairée
    if (evToken.isEmpty || localToken.isEmpty || evToken != localToken) {
      return false;
    }

    final currentRaceState = _ref.read(raceControllerProvider);
    final isMatch = matchesCurrentUserForPublicJoin(
      event: data,
      storedDeviceToken: storedToken,
      storedUserId: storedUserId,
      authUserId: user?.id,
      authLogin: user?.login,
      raceMyUserId: currentRaceState.myUserId,
    );
    if (!isMatch) return false;

    // Bloquer si course en cours, compte à rebours d'un autre salon, ou déjà engagé ici.
    if (shouldBlockPublicAutoJoin(
      currentState: currentRaceState,
      incomingRaceId: evRaceId,
    )) {
      return false;
    }

    // Déduplication si plusieurs paquets identiques arrivent coup sur coup
    if (_lastHandledKey == eventKey) {
      return false;
    }

    _inFlight = true;
    try {
      await _ref.read(raceControllerProvider.notifier).joinPublicRace();
      if (_disposed) return false;

      _lastHandledKey = eventKey;
      final updatedState = _ref.read(raceControllerProvider);
      final targetRaceId =
          updatedState.raceId.isNotEmpty ? updatedState.raceId : evRaceId;
      final rawTarget = data['targetDistance'];
      final targetDistance = updatedState.targetDistance > 0
          ? updatedState.targetDistance.toDouble()
          : (rawTarget is num && rawTarget > 0 ? rawTarget.toDouble() : 2000.0);

      final nav = navigatorOverride ?? rootNavigatorKey.currentState;
      if (nav != null && nav.mounted) {
        nav.pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => RaceScreen(
              mode: RaceEntryMode.publicRace,
              roomId: targetRaceId,
              targetDistance: targetDistance,
            ),
          ),
          (route) => false,
        );
      }
      return true;
    } catch (e) {
      debugPrint('[GarminPublicAutoJoin] Auto-join failed (race=$evRaceId): $e');
      return false;
    } finally {
      _inFlight = false;
    }
  }

  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _raceStateSub?.close();
    _authSub?.close();
  }
}
