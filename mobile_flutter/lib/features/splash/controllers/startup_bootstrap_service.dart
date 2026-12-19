import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/clock_sync_utils.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';

enum HotStartScenario {
  guest,
  knownWithPrivateRoom,
  knownNoPrivateRoom,
}

enum StartupStep {
  authenticating,
  loadingProfile,
  checkingRooms,
  preparing3D,
  ready,
}

class StartupContext {
  final HotStartScenario scenario;
  final UserProfile? user;
  final bool isAuthenticatedMember;
  final String? activePrivateRoomId;
  final String? activePrivateRoomTitle;
  final String? activePrivateRoomCode;
  final int? nextPublicCountdownSec;
  final int? nextPublicStartAtServerMs;
  final int nextPublicTargetDistance;
  final int nextPublicParticipantsCount;
  final String? guestPseudo;

  const StartupContext({
    required this.scenario,
    this.user,
    this.isAuthenticatedMember = false,
    this.activePrivateRoomId,
    this.activePrivateRoomTitle,
    this.activePrivateRoomCode,
    this.nextPublicCountdownSec,
    this.nextPublicStartAtServerMs,
    this.nextPublicTargetDistance = 2000,
    this.nextPublicParticipantsCount = 0,
    this.guestPseudo,
  });
}

class StartupBootstrapState {
  final StartupStep step;
  final double progress;
  final StartupContext? context;

  const StartupBootstrapState({
    this.step = StartupStep.authenticating,
    this.progress = 0.08,
    this.context,
  });

  StartupBootstrapState copyWith({
    StartupStep? step,
    double? progress,
    StartupContext? context,
  }) {
    return StartupBootstrapState(
      step: step ?? this.step,
      progress: progress ?? this.progress,
      context: context ?? this.context,
    );
  }
}

/// Résout le scénario Hot Start à partir du profil et d'un éventuel salon privé actif.
HotStartScenario resolveHotStartScenario({
  required bool isAuthenticatedMember,
  required String? activePrivateRoomId,
}) {
  if (!isAuthenticatedMember) {
    return HotStartScenario.guest;
  }
  if (activePrivateRoomId != null && activePrivateRoomId.trim().isNotEmpty) {
    return HotStartScenario.knownWithPrivateRoom;
  }
  return HotStartScenario.knownNoPrivateRoom;
}

/// Extrait le premier salon privé actif ou en attente depuis la réponse API.
({String id, String title, String code})? extractFirstActivePrivateRoom(
  dynamic rawData, {
  String defaultTitle = 'Private Room',
}) {
  List<dynamic> rawRooms = const [];
  if (rawData is List) {
    rawRooms = rawData;
  } else if (rawData is Map) {
    final list = rawData['rooms'] ?? rawData['races'] ?? rawData['data'];
    if (list is List) {
      rawRooms = list;
    }
  }

  for (final item in rawRooms) {
    if (item is! Map) continue;
    final status = (item['status'] ?? '').toString().trim().toLowerCase();
    const closedStatuses = {'finished', 'completed', 'closed', 'cancelled', 'abandoned'};
    if (closedStatuses.contains(status)) continue;

    final id = (item['id'] ?? item['raceId'] ?? item['roomCode'] ?? item['code'] ?? '')
        .toString()
        .trim();
    if (id.isEmpty) continue;

    final title = (item['title'] ?? item['name'] ?? defaultTitle).toString().trim();
    final code = (item['roomCode'] ?? item['code'] ?? id).toString().trim();
    return (id: id, title: title.isEmpty ? defaultTitle : title, code: code);
  }

  return null;
}

final startupBootstrapProvider =
    StateNotifierProvider.autoDispose<StartupBootstrapController, StartupBootstrapState>((ref) {
  return StartupBootstrapController(ref);
});

class StartupBootstrapController extends StateNotifier<StartupBootstrapState> {
  final Ref _ref;
  bool _started = false;

  StartupBootstrapController(this._ref) : super(const StartupBootstrapState());

  Future<StartupContext> runBootstrap({
    Duration minDisplayDuration = const Duration(milliseconds: 1600),
    Duration networkTimeout = const Duration(seconds: 6),
  }) async {
    if (_started && state.context != null) {
      return state.context!;
    }
    _started = true;

    final stopwatch = Stopwatch()..start();

    state = const StartupBootstrapState(
      step: StartupStep.authenticating,
      progress: 0.18,
    );

    final authNotifier = _ref.read(authControllerProvider.notifier);
    try {
      await authNotifier.initializationDone.timeout(networkTimeout);
    } catch (_) {
      // Fallback non-bloquant si l'initialisation dépasse le timeout
    }

    if (!mounted) {
      return const StartupContext(scenario: HotStartScenario.guest);
    }

    final user = _ref.read(authControllerProvider).valueOrNull;
    final isMember = authNotifier.isAuthenticatedMember;

    state = state.copyWith(
      step: StartupStep.loadingProfile,
      progress: 0.45,
    );

    final api = _ref.read(apiClientProvider);
    final socketService = _ref.read(realtimeSocketServiceProvider);

    String? privateRoomId;
    String? privateRoomTitle;
    String? privateRoomCode;
    int? nextCountdownSec;
    int? nextStartAtServerMs;
    int nextTargetDist = 2000;
    int nextParticipantsCount = 0;

    state = state.copyWith(
      step: StartupStep.checkingRooms,
      progress: 0.68,
    );

    final Future<void> privateRoomsTask = (isMember && user != null)
        ? () async {
            try {
              final res = await api
                  .listPrivateRaces(userId: user.id, activeOnly: true)
                  .timeout(networkTimeout);
              if (res.statusCode == 200) {
                final room = extractFirstActivePrivateRoom(
                  res.data,
                  defaultTitle: _ref.read(i18nProvider.notifier).t('room_default_title'),
                );
                if (room != null) {
                  privateRoomId = room.id;
                  privateRoomTitle = room.title;
                  privateRoomCode = room.code;
                }
              }
            } catch (_) {}
          }()
        : Future<void>.value();

    final Future<void> nextPublicTask = () async {
      try {
        final res = await api.getNextPublicRace().timeout(networkTimeout);
        if (res.statusCode == 200 && res.data is Map) {
          final data = Map<String, dynamic>.from(res.data as Map);
          final raceObj = data['race'] is Map
              ? Map<String, dynamic>.from(data['race'] as Map)
              : null;
          final rawCd = data['secondsRemaining'] ?? raceObj?['secondsRemaining'];
          final fallbackCd = rawCd is num ? rawCd.toInt() : null;
          final timing = extractTimingFromPayload(
            data,
            syncedServerNowMs: socketService.getSyncedServerNowMs(),
            fallbackCountdownSec: fallbackCd,
            preferCountdownWhenPostRacePause: true,
          );
          if (timing.serverNowMs != null) {
            socketService.seedClockOffsetFromServerNow(timing.serverNowMs);
          }
          nextStartAtServerMs = timing.startAtServerMs;
          if (nextStartAtServerMs != null) {
            nextCountdownSec = computeDeterministicCountdownSeconds(
              nextStartAtServerMs!,
              socketService.getSyncedServerNowMs(),
            );
          } else if (fallbackCd != null) {
            nextCountdownSec = fallbackCd;
          }
          final rawDist = data['targetDistance'] ?? raceObj?['targetDistance'];
          if (rawDist is num && rawDist > 0) {
            nextTargetDist = rawDist.toInt();
          }
          final participants = raceObj?['participants'];
          if (participants is List) {
            nextParticipantsCount = participants.length;
          }
        }
      } catch (_) {}
    }();

    await Future.wait([privateRoomsTask, nextPublicTask]);

    if (!mounted) {
      return const StartupContext(scenario: HotStartScenario.guest);
    }

    state = state.copyWith(
      step: StartupStep.preparing3D,
      progress: 0.88,
    );

    final elapsed = stopwatch.elapsed;
    if (elapsed < minDisplayDuration) {
      await Future.delayed(minDisplayDuration - elapsed);
    }

    final scenario = resolveHotStartScenario(
      isAuthenticatedMember: isMember,
      activePrivateRoomId: privateRoomId,
    );

    final guestPseudo = isMember
        ? null
        : await _ref.read(secureStorageServiceProvider).getOrCreateGuestPseudo();

    final ctx = StartupContext(
      scenario: scenario,
      user: user,
      isAuthenticatedMember: isMember,
      activePrivateRoomId: privateRoomId,
      activePrivateRoomTitle: privateRoomTitle,
      activePrivateRoomCode: privateRoomCode,
      nextPublicCountdownSec: nextStartAtServerMs != null
          ? computeDeterministicCountdownSeconds(
              nextStartAtServerMs!,
              socketService.getSyncedServerNowMs(),
            )
          : nextCountdownSec,
      nextPublicStartAtServerMs: nextStartAtServerMs,
      nextPublicTargetDistance: nextTargetDist,
      nextPublicParticipantsCount: nextParticipantsCount,
      guestPseudo: guestPseudo,
    );

    if (mounted) {
      state = StartupBootstrapState(
        step: StartupStep.ready,
        progress: 1.0,
        context: ctx,
      );
    }

    return ctx;
  }
}
