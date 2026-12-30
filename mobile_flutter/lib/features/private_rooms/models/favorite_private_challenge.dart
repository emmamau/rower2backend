import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/secure_storage_service.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../race/models/regatta_preferences.dart';
import 'private_room_models.dart';
import 'room_creation_prefs.dart';

/// Configuration complète d'un défi privé enregistré en favori par l'utilisateur
/// pour relance rapide en un geste depuis la modale d'accueil.
class FavoritePrivateChallenge {
  final String gameModeApiValue;
  final RoomCreationModePrefs prefs;
  final int? savedTimeHour;
  final int? savedTimeMinute;
  final String savedAtIso;

  const FavoritePrivateChallenge({
    required this.gameModeApiValue,
    required this.prefs,
    this.savedTimeHour,
    this.savedTimeMinute,
    required this.savedAtIso,
  });

  PrivateGameMode get gameMode => PrivateGameMode.fromString(gameModeApiValue);

  /// Indique si la recréation de ce favori requiert la saisie d'une nouvelle date
  /// (duel 1v1 ou salon multijoueur programmé).
  bool get requiresDateSelection =>
      gameMode == PrivateGameMode.duel1v1 ||
      (gameMode == PrivateGameMode.multi && prefs.startMode == 'scheduled');

  int get effectiveHour {
    if (savedTimeHour != null) return savedTimeHour!.clamp(0, 23);
    final rawIso = gameMode == PrivateGameMode.duel1v1
        ? prefs.duelSlotStartIso
        : prefs.scheduledDateTimeIso;
    final parsed = rawIso != null ? DateTime.tryParse(rawIso)?.toLocal() : null;
    return parsed?.hour ?? 18;
  }

  int get effectiveMinute {
    if (savedTimeMinute != null) return savedTimeMinute!.clamp(0, 59);
    final rawIso = gameMode == PrivateGameMode.duel1v1
        ? prefs.duelSlotStartIso
        : prefs.scheduledDateTimeIso;
    final parsed = rawIso != null ? DateTime.tryParse(rawIso)?.toLocal() : null;
    return parsed?.minute ?? 0;
  }

  String get formattedSavedTime =>
      '${effectiveHour.toString().padLeft(2, '0')}:${effectiveMinute.toString().padLeft(2, '0')}';

  /// Propose la prochaine occurrence future correspondant à l'heure enregistrée
  /// (aujourd'hui si l'heure n'est pas encore passée d'ici 2 min, sinon demain).
  DateTime defaultNextDateTime({DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final todayCandidate = DateTime(
      refNow.year,
      refNow.month,
      refNow.day,
      effectiveHour,
      effectiveMinute,
    );
    if (todayCandidate.isAfter(refNow.add(const Duration(minutes: 2)))) {
      return todayCandidate;
    }
    final tomorrow = refNow.add(const Duration(days: 1));
    return DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      effectiveHour,
      effectiveMinute,
    );
  }

  /// Combine une date choisie par l'utilisateur avec l'heure conservée dans le favori.
  DateTime combineDateWithSavedTime(
    DateTime pickedDate, {
    int? overrideHour,
    int? overrideMinute,
  }) {
    return DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      (overrideHour ?? effectiveHour).clamp(0, 23),
      (overrideMinute ?? effectiveMinute).clamp(0, 59),
    );
  }

  /// Construit le payload exact de `POST /api/v1/races/private` à partir du favori.
  Map<String, dynamic> buildCreatePrivateRacePayload({
    required UserProfile user,
    required String deviceToken,
    required String defaultTitle,
    DateTime? scheduledStartLocal,
  }) {
    final mode = gameMode;
    final isSolo = mode == PrivateGameMode.solo;
    final isBotDuel = mode == PrivateGameMode.botDuel;
    final dist = (prefs.targetDistance ?? 2000).clamp(100, 100000);
    final maxP = isSolo
        ? 1
        : isBotDuel
            ? 2
            : (prefs.maxParticipants ?? 5).clamp(2, 100);
    final rawTitle = (prefs.roomTitle ?? '').trim();
    final title = rawTitle.isNotEmpty ? rawTitle : defaultTitle;
    final startMode = mode == PrivateGameMode.multi
        ? (prefs.startMode == 'scheduled' ? 'scheduled' : 'manual')
        : 'manual';
    final effectiveScheduled = scheduledStartLocal ?? defaultNextDateTime();
    final timezone = (prefs.selectedTimezone ?? '').trim().isNotEmpty
        ? prefs.selectedTimezone!.trim()
        : 'Europe/Paris';
    final botMaxPace =
        (prefs.botMaxPace ?? 145).clamp(kBotPaceMinSeconds, kBotPaceMaxSeconds);
    final botMinPace =
        (prefs.botMinPace ?? 165).clamp(kBotPaceMinSeconds, kBotPaceMaxSeconds);
    final multiBotCount = (prefs.multiBotCount ?? 0).clamp(0, 20);
    final coachEnabled = isBotDuel && prefs.coachModeEnabled == true;
    final coachType = prefs.coachModeType == 'plan' ? 'plan' : 'ghost';
    final soloStart =
        prefs.soloStartMode == 'countdown' ? 'countdown' : 'first_stroke';
    final scenery = user.canChooseEnvironment
        ? Regatta3DScenery.fromString(prefs.sceneryName).name
        : Regatta3DScenery.nature.name;
    final inviteeValues = (prefs.invitees ?? const <SavedInviteeEntry>[])
        .map((e) => e.value.trim())
        .where((v) => v.isNotEmpty)
        .toList();

    return <String, dynamic>{
      'title': title,
      'targetDistance': dist,
      'maxParticipants': maxP,
      'hostUserId': user.id,
      'hostUserName': user.displayPseudo,
      if (deviceToken.isNotEmpty) 'deviceToken': deviceToken,
      'startMode': startMode,
      if (mode == PrivateGameMode.multi && startMode == 'scheduled') ...{
        'scheduledStartTime': effectiveScheduled.toUtc().toIso8601String(),
        'timezone': timezone,
      },
      'botCount': isBotDuel
          ? 1
          : (mode == PrivateGameMode.multi ? multiBotCount : 0),
      if (!isBotDuel) 'botMinPace': botMinPace,
      'botMaxPace': botMaxPace,
      'requireApproval':
          mode == PrivateGameMode.multi ? (prefs.requireApproval == true) : false,
      if (mode == PrivateGameMode.multi && inviteeValues.isNotEmpty)
        'invitees': inviteeValues,
      if (isSolo || isBotDuel)
        'botStartMode': isSolo ? soloStart : 'first_stroke',
      'isBotDuel': isBotDuel,
      if (coachEnabled) 'coachMode': coachType,
      if (coachEnabled &&
          coachType == 'plan' &&
          (prefs.selectedCoachPlanId ?? '').isNotEmpty)
        'coachPlanId': prefs.selectedCoachPlanId,
      'isDuel1v1': false,
      'isSolo': isSolo,
      'adminAsSpectator': false,
      'hostParticipates': true,
      'gameMode': mode.apiValue,
      'mode': mode.apiValue,
      'scenery': scenery,
    };
  }

  /// Construit le payload exact de `POST /api/duels/challenge` à partir du favori.
  Map<String, dynamic> buildCreateDuelPayload({
    required UserProfile user,
    required DateTime slotStartLocal,
  }) {
    final rawTarget = (prefs.duelTargetLogin ?? '').trim();
    final target = rawTarget.contains('@') && rawTarget.contains('.')
        ? rawTarget
        : rawTarget.replaceFirst(RegExp(r'^@+'), '').trim();
    final durationMin = (prefs.duelDurationMinutes ?? 60).clamp(15, 240);
    final dist = (prefs.targetDistance ?? 2000).clamp(100, 100000);
    final timezone = (prefs.selectedTimezone ?? '').trim().isNotEmpty
        ? prefs.selectedTimezone!.trim()
        : 'Europe/Paris';
    final scenery = user.canChooseEnvironment
        ? Regatta3DScenery.fromString(prefs.sceneryName).name
        : Regatta3DScenery.nature.name;
    final rawTitle = (prefs.roomTitle ?? '').trim();

    return <String, dynamic>{
      'challengerId': user.id,
      'challengedLogin': target,
      'slotStart': slotStartLocal.toUtc().toIso8601String(),
      'slotEnd':
          slotStartLocal.add(Duration(minutes: durationMin)).toUtc().toIso8601String(),
      'durationMinutes': durationMin,
      'targetDistance': dist,
      'timezone': timezone,
      'scenery': scenery,
      if (rawTitle.isNotEmpty) 'title': rawTitle,
    };
  }

  /// Vérifie si la configuration courante du formulaire correspond exactement au favori sauvegardé.
  bool matchesConfig(
    PrivateGameMode mode,
    RoomCreationModePrefs current, {
    int? hour,
    int? minute,
  }) {
    if (gameMode != mode) return false;
    if ((prefs.roomTitle ?? '').trim() != (current.roomTitle ?? '').trim()) return false;
    if ((prefs.targetDistance ?? 2000) != (current.targetDistance ?? 2000)) return false;
    if ((prefs.sceneryName ?? 'nature') != (current.sceneryName ?? 'nature')) return false;

    switch (mode) {
      case PrivateGameMode.solo:
        return (prefs.soloStartMode ?? 'first_stroke') ==
            (current.soloStartMode ?? 'first_stroke');
      case PrivateGameMode.botDuel:
        return (prefs.botMaxPace ?? 145) == (current.botMaxPace ?? 145) &&
            (prefs.isCustomBotPace ?? false) == (current.isCustomBotPace ?? false) &&
            (prefs.coachModeEnabled ?? false) == (current.coachModeEnabled ?? false) &&
            (prefs.coachModeType ?? 'ghost') == (current.coachModeType ?? 'ghost') &&
            (prefs.selectedCoachPlanId ?? '') == (current.selectedCoachPlanId ?? '');
      case PrivateGameMode.duel1v1:
        return (prefs.duelTargetLogin ?? '').trim() ==
                (current.duelTargetLogin ?? '').trim() &&
            (prefs.duelDurationMinutes ?? 60) ==
                (current.duelDurationMinutes ?? 60) &&
            (prefs.selectedTimezone ?? 'Europe/Paris') ==
                (current.selectedTimezone ?? 'Europe/Paris') &&
            (hour == null || effectiveHour == hour) &&
            (minute == null || effectiveMinute == minute);
      case PrivateGameMode.multi:
        final savedInv = (prefs.invitees ?? const <SavedInviteeEntry>[])
            .map((e) => e.value)
            .join(',');
        final curInv = (current.invitees ?? const <SavedInviteeEntry>[])
            .map((e) => e.value)
            .join(',');
        final startMatch = (prefs.startMode ?? 'manual') ==
            (current.startMode ?? 'manual');
        final timeMatch = (prefs.startMode != 'scheduled') ||
            ((hour == null || effectiveHour == hour) &&
                (minute == null || effectiveMinute == minute));
        return startMatch &&
            timeMatch &&
            (prefs.maxParticipants ?? 5) == (current.maxParticipants ?? 5) &&
            (prefs.multiBotCount ?? 0) == (current.multiBotCount ?? 0) &&
            (prefs.botMinPace ?? 165) == (current.botMinPace ?? 165) &&
            (prefs.botMaxPace ?? 145) == (current.botMaxPace ?? 145) &&
            (prefs.requireApproval ?? false) == (current.requireApproval ?? false) &&
            (prefs.selectedTimezone ?? 'Europe/Paris') ==
                (current.selectedTimezone ?? 'Europe/Paris') &&
            savedInv == curInv;
    }
  }

  factory FavoritePrivateChallenge.fromJson(Map<String, dynamic> json) {
    final rawPrefs = json['prefs'];
    final prefsMap = rawPrefs is Map
        ? Map<String, dynamic>.from(rawPrefs)
        : const <String, dynamic>{};
    return FavoritePrivateChallenge(
      gameModeApiValue: (json['gameMode'] ?? 'solo').toString(),
      prefs: RoomCreationModePrefs.fromJson(prefsMap),
      savedTimeHour: (json['savedTimeHour'] as num?)?.toInt(),
      savedTimeMinute: (json['savedTimeMinute'] as num?)?.toInt(),
      savedAtIso: (json['savedAtIso'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'gameMode': gameModeApiValue,
      'prefs': prefs.toJson(),
      if (savedTimeHour != null) 'savedTimeHour': savedTimeHour,
      if (savedTimeMinute != null) 'savedTimeMinute': savedTimeMinute,
      'savedAtIso': savedAtIso,
    };
  }
}

abstract class FavoritePrivateChallengeRepository {
  Future<FavoritePrivateChallenge?> load(String userId);
  Future<void> save(String userId, FavoritePrivateChallenge favorite);
  Future<void> clear(String userId);
}

class SecureFavoritePrivateChallengeRepository
    implements FavoritePrivateChallengeRepository {
  static const String _keyPrefix = 'favorite_private_challenge_v1:';
  final SecureStorageService _storage;

  SecureFavoritePrivateChallengeRepository(this._storage);

  static String storageKeyForUser(String userId) {
    final normalized = userId.trim().toLowerCase();
    return '$_keyPrefix${normalized.isEmpty ? 'anonymous' : normalized}';
  }

  @override
  Future<FavoritePrivateChallenge?> load(String userId) async {
    try {
      final raw = await _storage.readString(storageKeyForUser(userId));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return FavoritePrivateChallenge.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(String userId, FavoritePrivateChallenge favorite) async {
    try {
      await _storage.writeString(
        storageKeyForUser(userId),
        jsonEncode(favorite.toJson()),
      );
    } catch (_) {
      // Ignore storage errors silently
    }
  }

  @override
  Future<void> clear(String userId) async {
    try {
      await _storage.writeString(storageKeyForUser(userId), '');
    } catch (_) {
      // Ignore storage errors silently
    }
  }
}

final favoritePrivateChallengeRepositoryProvider =
    Provider<FavoritePrivateChallengeRepository>((ref) {
  return SecureFavoritePrivateChallengeRepository(
    ref.read(secureStorageServiceProvider),
  );
});

class FavoritePrivateChallengeNotifier
    extends StateNotifier<FavoritePrivateChallenge?> {
  final FavoritePrivateChallengeRepository _repo;
  String _activeUserId;
  int _opVersion = 0;

  FavoritePrivateChallengeNotifier(
    this._repo,
    this._activeUserId, {
    FavoritePrivateChallenge? initialState,
  }) : super(initialState) {
    if (initialState == null && _activeUserId.isNotEmpty) {
      loadForUser(_activeUserId);
    }
  }

  Future<void> loadForUser(String userId) async {
    _activeUserId = userId.trim();
    final version = ++_opVersion;
    final loaded = await _repo.load(_activeUserId);
    if (mounted && version == _opVersion) {
      state = loaded;
    }
  }

  Future<void> saveFavorite(
    String userId,
    FavoritePrivateChallenge favorite,
  ) async {
    _activeUserId = userId.trim();
    ++_opVersion;
    state = favorite;
    await _repo.save(_activeUserId, favorite);
  }

  Future<void> clearFavorite(String userId) async {
    _activeUserId = userId.trim();
    ++_opVersion;
    state = null;
    await _repo.clear(_activeUserId);
  }
}

final favoritePrivateChallengeProvider = StateNotifierProvider<
    FavoritePrivateChallengeNotifier, FavoritePrivateChallenge?>((ref) {
  final repo = ref.watch(favoritePrivateChallengeRepositoryProvider);
  final userId = ref.watch(
    authControllerProvider.select((asyncUser) => asyncUser.valueOrNull?.id ?? ''),
  );
  return FavoritePrivateChallengeNotifier(repo, userId);
});
