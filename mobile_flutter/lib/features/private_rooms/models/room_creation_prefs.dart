import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/secure_storage_service.dart';
import '../widgets/invitee_autocomplete_field.dart';

class SavedInviteeEntry {
  final String value;
  final String label;
  final bool isResolvedUser;
  final String? league;

  const SavedInviteeEntry({
    required this.value,
    required this.label,
    required this.isResolvedUser,
    this.league,
  });

  factory SavedInviteeEntry.fromSelected(SelectedInvitee invitee) {
    return SavedInviteeEntry(
      value: invitee.value,
      label: invitee.label,
      isResolvedUser: invitee.isResolvedUser,
      league: invitee.league,
    );
  }

  SelectedInvitee toSelected() {
    return SelectedInvitee(
      value: value,
      label: label,
      isResolvedUser: isResolvedUser,
      league: league,
    );
  }

  factory SavedInviteeEntry.fromJson(Map<String, dynamic> json) {
    return SavedInviteeEntry(
      value: (json['value'] ?? '').toString().trim(),
      label: (json['label'] ?? json['value'] ?? '').toString().trim(),
      isResolvedUser: json['isResolvedUser'] == true,
      league: json['league']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'value': value,
      'label': label,
      'isResolvedUser': isResolvedUser,
      if (league != null && league!.isNotEmpty) 'league': league,
    };
  }
}

class RoomCreationModePrefs {
  final String? roomTitle;
  final int? targetDistance;
  final String? sceneryName;
  // Solo
  final String? soloStartMode;
  // Bot Duel
  final int? botMaxPace;
  final bool? isCustomBotPace;
  final bool? coachModeEnabled;
  final String? coachModeType;
  final String? selectedCoachPlanId;
  // Duel 1v1
  final String? duelTargetLogin;
  final String? duelSlotStartIso;
  final int? duelDurationMinutes;
  final String? duelFilterLeague;
  final String? duelFilterGender;
  final String? selectedTimezone;
  // Multi
  final int? maxParticipants;
  final String? startMode;
  final String? scheduledDateTimeIso;
  final int? multiBotCount;
  final int? botMinPace;
  final bool? requireApproval;
  final List<SavedInviteeEntry>? invitees;
  final bool? friendsOnly;

  const RoomCreationModePrefs({
    this.roomTitle,
    this.targetDistance,
    this.sceneryName,
    this.soloStartMode,
    this.botMaxPace,
    this.isCustomBotPace,
    this.coachModeEnabled,
    this.coachModeType,
    this.selectedCoachPlanId,
    this.duelTargetLogin,
    this.duelSlotStartIso,
    this.duelDurationMinutes,
    this.duelFilterLeague,
    this.duelFilterGender,
    this.selectedTimezone,
    this.maxParticipants,
    this.startMode,
    this.scheduledDateTimeIso,
    this.multiBotCount,
    this.botMinPace,
    this.requireApproval,
    this.invitees,
    this.friendsOnly,
  });

  factory RoomCreationModePrefs.fromJson(Map<String, dynamic> json) {
    final rawInvitees = json['invitees'];
    List<SavedInviteeEntry>? parsedInvitees;
    if (rawInvitees is List) {
      parsedInvitees = rawInvitees
          .whereType<Map>()
          .map((m) => SavedInviteeEntry.fromJson(Map<String, dynamic>.from(m)))
          .where((e) => e.value.isNotEmpty)
          .toList();
    }
    return RoomCreationModePrefs(
      roomTitle: json['roomTitle']?.toString(),
      targetDistance: (json['targetDistance'] as num?)?.toInt(),
      sceneryName: json['sceneryName']?.toString(),
      soloStartMode: json['soloStartMode']?.toString(),
      botMaxPace: (json['botMaxPace'] as num?)?.toInt(),
      isCustomBotPace: json['isCustomBotPace'] as bool?,
      coachModeEnabled: json['coachModeEnabled'] as bool?,
      coachModeType: json['coachModeType']?.toString(),
      selectedCoachPlanId: json['selectedCoachPlanId']?.toString(),
      duelTargetLogin: json['duelTargetLogin']?.toString(),
      duelSlotStartIso: json['duelSlotStartIso']?.toString(),
      duelDurationMinutes: (json['duelDurationMinutes'] as num?)?.toInt(),
      duelFilterLeague: json['duelFilterLeague']?.toString(),
      duelFilterGender: json['duelFilterGender']?.toString(),
      selectedTimezone: json['selectedTimezone']?.toString(),
      maxParticipants: (json['maxParticipants'] as num?)?.toInt(),
      startMode: json['startMode']?.toString(),
      scheduledDateTimeIso: json['scheduledDateTimeIso']?.toString(),
      multiBotCount: (json['multiBotCount'] as num?)?.toInt(),
      botMinPace: (json['botMinPace'] as num?)?.toInt(),
      requireApproval: json['requireApproval'] as bool?,
      invitees: parsedInvitees,
      friendsOnly: json['friendsOnly'] as bool?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (roomTitle != null) 'roomTitle': roomTitle,
      if (targetDistance != null) 'targetDistance': targetDistance,
      if (sceneryName != null) 'sceneryName': sceneryName,
      if (soloStartMode != null) 'soloStartMode': soloStartMode,
      if (botMaxPace != null) 'botMaxPace': botMaxPace,
      if (isCustomBotPace != null) 'isCustomBotPace': isCustomBotPace,
      if (coachModeEnabled != null) 'coachModeEnabled': coachModeEnabled,
      if (coachModeType != null) 'coachModeType': coachModeType,
      if (selectedCoachPlanId != null) 'selectedCoachPlanId': selectedCoachPlanId,
      if (duelTargetLogin != null) 'duelTargetLogin': duelTargetLogin,
      if (duelSlotStartIso != null) 'duelSlotStartIso': duelSlotStartIso,
      if (duelDurationMinutes != null) 'duelDurationMinutes': duelDurationMinutes,
      if (duelFilterLeague != null) 'duelFilterLeague': duelFilterLeague,
      if (duelFilterGender != null) 'duelFilterGender': duelFilterGender,
      if (selectedTimezone != null) 'selectedTimezone': selectedTimezone,
      if (maxParticipants != null) 'maxParticipants': maxParticipants,
      if (startMode != null) 'startMode': startMode,
      if (scheduledDateTimeIso != null) 'scheduledDateTimeIso': scheduledDateTimeIso,
      if (multiBotCount != null) 'multiBotCount': multiBotCount,
      if (botMinPace != null) 'botMinPace': botMinPace,
      if (requireApproval != null) 'requireApproval': requireApproval,
      if (invitees != null) 'invitees': invitees!.map((e) => e.toJson()).toList(),
      if (friendsOnly != null) 'friendsOnly': friendsOnly,
    };
  }

  /// Normalise les dates/horaires mémorisés pour ne jamais pré-remplir
  /// un créneau déjà passé.
  RoomCreationModePrefs resolveForRestore({DateTime? now}) {
    final refNow = now ?? DateTime.now();

    String? resolvedStartMode = startMode;
    String? resolvedScheduledIso = scheduledDateTimeIso;
    if (resolvedScheduledIso != null) {
      final parsed = DateTime.tryParse(resolvedScheduledIso);
      if (parsed == null || !parsed.isAfter(refNow)) {
        if (resolvedStartMode == 'scheduled') {
          resolvedStartMode = 'manual';
        }
        resolvedScheduledIso = refNow.add(const Duration(hours: 1)).toIso8601String();
      }
    } else if (resolvedStartMode == 'scheduled') {
      resolvedStartMode = 'manual';
      resolvedScheduledIso = refNow.add(const Duration(hours: 1)).toIso8601String();
    }

    String? resolvedDuelSlotIso = duelSlotStartIso;
    if (resolvedDuelSlotIso != null) {
      final parsed = DateTime.tryParse(resolvedDuelSlotIso);
      if (parsed == null || !parsed.isAfter(refNow)) {
        resolvedDuelSlotIso = refNow.add(const Duration(hours: 2)).toIso8601String();
      }
    }

    return RoomCreationModePrefs(
      roomTitle: roomTitle,
      targetDistance: targetDistance,
      sceneryName: sceneryName,
      soloStartMode: soloStartMode,
      botMaxPace: botMaxPace,
      isCustomBotPace: isCustomBotPace,
      coachModeEnabled: coachModeEnabled,
      coachModeType: coachModeType,
      selectedCoachPlanId: selectedCoachPlanId,
      duelTargetLogin: duelTargetLogin,
      duelSlotStartIso: resolvedDuelSlotIso,
      duelDurationMinutes: duelDurationMinutes,
      duelFilterLeague: duelFilterLeague,
      duelFilterGender: duelFilterGender,
      selectedTimezone: selectedTimezone,
      maxParticipants: maxParticipants,
      startMode: resolvedStartMode,
      scheduledDateTimeIso: resolvedScheduledIso,
      multiBotCount: multiBotCount,
      botMinPace: botMinPace,
      requireApproval: requireApproval,
      invitees: invitees,
      friendsOnly: friendsOnly,
    );
  }
}

class RoomCreationPrefsStore {
  final String? lastGameModeApiValue;
  final Map<String, RoomCreationModePrefs> modes;

  const RoomCreationPrefsStore({
    this.lastGameModeApiValue,
    this.modes = const {},
  });

  factory RoomCreationPrefsStore.fromJson(Map<String, dynamic> json) {
    final rawModes = json['modes'];
    final parsedModes = <String, RoomCreationModePrefs>{};
    if (rawModes is Map) {
      for (final entry in rawModes.entries) {
        if (entry.value is Map) {
          parsedModes[entry.key.toString()] = RoomCreationModePrefs.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }
    return RoomCreationPrefsStore(
      lastGameModeApiValue: json['lastGameMode']?.toString(),
      modes: parsedModes,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (lastGameModeApiValue != null) 'lastGameMode': lastGameModeApiValue,
      'modes': {
        for (final e in modes.entries) e.key: e.value.toJson(),
      },
    };
  }
}

abstract class RoomCreationPrefsRepository {
  Future<RoomCreationPrefsStore> load(String userId);
  Future<void> saveModePrefs(
    String userId,
    String modeApiValue,
    RoomCreationModePrefs prefs,
  );
}

class SecureRoomCreationPrefsRepository implements RoomCreationPrefsRepository {
  static const String _keyPrefix = 'room_creation_prefs_v1:';
  final SecureStorageService _storage;

  SecureRoomCreationPrefsRepository(this._storage);

  static String storageKeyForUser(String userId) {
    final normalized = userId.trim().toLowerCase();
    return '$_keyPrefix${normalized.isEmpty ? 'anonymous' : normalized}';
  }

  @override
  Future<RoomCreationPrefsStore> load(String userId) async {
    try {
      final raw = await _storage.readValue(storageKeyForUser(userId));
      if (raw == null || raw.trim().isEmpty) {
        return const RoomCreationPrefsStore();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const RoomCreationPrefsStore();
      return RoomCreationPrefsStore.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const RoomCreationPrefsStore();
    }
  }

  @override
  Future<void> saveModePrefs(
    String userId,
    String modeApiValue,
    RoomCreationModePrefs prefs,
  ) async {
    try {
      final current = await load(userId);
      final updatedModes = Map<String, RoomCreationModePrefs>.from(current.modes)
        ..[modeApiValue] = prefs;
      final next = RoomCreationPrefsStore(
        lastGameModeApiValue: modeApiValue,
        modes: updatedModes,
      );
      await _storage.writeValue(
        storageKeyForUser(userId),
        jsonEncode(next.toJson()),
      );
    } catch (_) {
      // Ignore storage errors silently
    }
  }
}

final roomCreationPrefsRepositoryProvider =
    Provider<RoomCreationPrefsRepository>((ref) {
  return SecureRoomCreationPrefsRepository(ref.read(secureStorageServiceProvider));
});
