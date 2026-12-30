import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/web_launcher.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../../account/screens/subscription_screen.dart';
import '../../race/models/regatta_preferences.dart';
import '../models/favorite_private_challenge.dart';
import '../models/private_room_models.dart';
import '../models/coach_models.dart';
import '../models/room_creation_prefs.dart';
import 'coach_plan_editor_dialog.dart';
import 'invitee_autocomplete_field.dart';

class CreateRoomTab extends ConsumerStatefulWidget {
  final UserProfile user;
  final RoomCreationQuotaInfo quota;
  final bool isLoadingQuota;
  final VoidCallback onRefreshQuota;
  final void Function(PrivateRoomSummary room) onRoomCreated;
  final void Function(String message) onDuelCreated;

  const CreateRoomTab({
    super.key,
    required this.user,
    required this.quota,
    required this.isLoadingQuota,
    required this.onRefreshQuota,
    required this.onRoomCreated,
    required this.onDuelCreated,
  });

  @override
  ConsumerState<CreateRoomTab> createState() => _CreateRoomTabState();
}

class _CreateRoomTabState extends ConsumerState<CreateRoomTab> {
  PrivateGameMode _gameMode = PrivateGameMode.solo;
  String _soloStartMode = 'first_stroke'; // 'first_stroke' | 'countdown'

  final _titleController = TextEditingController();
  final _distanceController = TextEditingController(text: '2000');
  int _targetDistance = 2000;

  // Bot Duel
  int _botMaxPace = 145; // 2:25/500m
  bool _isCustomBotPace = false;
  final _customBotPaceController = TextEditingController(text: '2:25');
  String? _botPaceError;

  // Coach Mode (Club / Élite)
  bool _coachModeEnabled = false;
  String _coachModeType = 'ghost'; // 'ghost' | 'plan'
  GhostPrResult? _ghostPr;
  bool _loadingGhostPr = false;
  List<CoachPlan> _coachPlans = [];
  String? _selectedCoachPlanId;
  bool _loadingCoachPlans = false;

  // Décor 3D / ville du salon (réservé Compète / Club Elite / admin)
  Regatta3DScenery _selectedScenery = Regatta3DScenery.nature;

  bool get _canSelectScenery =>
      widget.user.canChooseEnvironment || widget.quota.canSelectCity;

  bool get _isClubEliteOrAdmin {
    if (widget.quota.isUserAdmin) return true;
    final t1 = (widget.user.subscriptionTier ?? '').toLowerCase().trim();
    final t2 = widget.quota.tier.toLowerCase().trim();
    const allowed = ['club_elite', 'premium', 'pro', 'elite_pro'];
    return allowed.contains(t1) || allowed.contains(t2);
  }

  // Multi
  int _maxParticipants = 5;
  String _startMode = 'manual'; // 'manual' | 'scheduled'
  DateTime _scheduledDateTime = DateTime.now().add(const Duration(hours: 1));
  String _selectedTimezone = 'Europe/Paris';
  int _multiBotCount = 0;
  int _botMinPace = 165;
  bool _requireApproval = false;
  List<SelectedInvitee> _multiInvitees = [];
  bool _multiFriendsOnly = false;

  // Duel 1v1
  final _duelTargetController = TextEditingController();
  DateTime _duelSlotStart = DateTime.now().add(const Duration(hours: 2));
  int _duelDurationMinutes = 60;
  String _duelFilterLeague = 'all';
  String _duelFilterGender = 'all';
  bool _duelFindFriendsOnly = false;
  bool _isSearchingPlayers = false;
  List<AvailableDuelPlayerModel> _availablePlayers = [];
  bool _hasSearchedPlayers = false;

  bool _isSubmitting = false;
  String? _errorMessage;
  bool _errorSuggestsUpgrade = false;
  RoomCreationPrefsStore? _prefsStore;

  @override
  void initState() {
    super.initState();
    _maxParticipants = _maxParticipants.clamp(2, widget.quota.maxParticipants.clamp(2, 100));
    _multiBotCount = _multiBotCount.clamp(0, widget.quota.maxBots.clamp(0, 20));
    _loadSavedPrefs();
  }

  Future<void> _loadSavedPrefs() async {
    final store = await ref.read(roomCreationPrefsRepositoryProvider).load(widget.user.id);
    if (!mounted) return;
    setState(() {
      _prefsStore = store;
      if (store.lastGameModeApiValue != null) {
        _gameMode = PrivateGameMode.fromString(store.lastGameModeApiValue);
      }
      _applyModePrefs(_gameMode);
    });
  }

  void _applyModePrefs(PrivateGameMode mode) {
    final raw = _prefsStore?.modes[mode.apiValue];
    if (raw == null) {
      if (mode == PrivateGameMode.multi) {
        _maxParticipants = _maxParticipants.clamp(2, widget.quota.maxParticipants.clamp(2, 100));
        _multiBotCount = _multiBotCount.clamp(0, widget.quota.maxBots.clamp(0, 20));
      }
      return;
    }

    final prefs = raw.resolveForRestore();
    if (prefs.roomTitle != null) {
      _titleController.text = prefs.roomTitle!;
    }
    if (prefs.targetDistance != null) {
      final maxDist = widget.quota.isUserAdmin ? 100000 : widget.quota.maxDistance;
      final clamped = prefs.targetDistance!.clamp(100, maxDist < 100 ? 100 : maxDist);
      _targetDistance = clamped;
      _distanceController.text = clamped.toString();
    }
    if (prefs.sceneryName != null) {
      _selectedScenery = _canSelectScenery
          ? Regatta3DScenery.fromString(prefs.sceneryName)
          : Regatta3DScenery.nature;
    }

    if (mode == PrivateGameMode.solo) {
      if (prefs.soloStartMode == 'first_stroke' || prefs.soloStartMode == 'countdown') {
        _soloStartMode = prefs.soloStartMode!;
      }
    } else if (mode == PrivateGameMode.botDuel) {
      if (prefs.botMaxPace != null) {
        _botMaxPace = prefs.botMaxPace!.clamp(kBotPaceMinSeconds, kBotPaceMaxSeconds);
      }
      _isCustomBotPace = prefs.isCustomBotPace ?? false;
      _customBotPaceController.text =
          '${_botMaxPace ~/ 60}:${(_botMaxPace % 60).toString().padLeft(2, '0')}';
      _botPaceError = null;
      if (_isClubEliteOrAdmin) {
        _coachModeEnabled = prefs.coachModeEnabled ?? false;
        if (prefs.coachModeType == 'ghost' || prefs.coachModeType == 'plan') {
          _coachModeType = prefs.coachModeType!;
        }
        _selectedCoachPlanId = prefs.selectedCoachPlanId;
      } else {
        _coachModeEnabled = false;
      }
    } else if (mode == PrivateGameMode.duel1v1) {
      if (prefs.duelTargetLogin != null) {
        _duelTargetController.text = prefs.duelTargetLogin!;
      }
      if (prefs.duelSlotStartIso != null) {
        final parsed = DateTime.tryParse(prefs.duelSlotStartIso!);
        if (parsed != null) {
          _duelSlotStart = parsed.toLocal();
        }
      }
      if (prefs.duelDurationMinutes != null) {
        _duelDurationMinutes = prefs.duelDurationMinutes!.clamp(15, 240);
      }
      if (prefs.duelFilterLeague != null && prefs.duelFilterLeague!.isNotEmpty) {
        _duelFilterLeague = prefs.duelFilterLeague!;
      }
      if (prefs.duelFilterGender != null && prefs.duelFilterGender!.isNotEmpty) {
        _duelFilterGender = prefs.duelFilterGender!;
      }
      if (prefs.friendsOnly != null) {
        _duelFindFriendsOnly = prefs.friendsOnly!;
      }
      if (prefs.selectedTimezone != null && prefs.selectedTimezone!.isNotEmpty) {
        _selectedTimezone = prefs.selectedTimezone!;
      }
    } else if (mode == PrivateGameMode.multi) {
      if (prefs.maxParticipants != null) {
        _maxParticipants = prefs.maxParticipants!.clamp(2, widget.quota.maxParticipants.clamp(2, 100));
      } else {
        _maxParticipants = _maxParticipants.clamp(2, widget.quota.maxParticipants.clamp(2, 100));
      }
      if (prefs.startMode == 'manual' || prefs.startMode == 'scheduled') {
        _startMode = prefs.startMode!;
      }
      if (prefs.scheduledDateTimeIso != null) {
        final parsed = DateTime.tryParse(prefs.scheduledDateTimeIso!);
        if (parsed != null) {
          _scheduledDateTime = parsed.toLocal();
        }
      }
      if (prefs.selectedTimezone != null && prefs.selectedTimezone!.isNotEmpty) {
        _selectedTimezone = prefs.selectedTimezone!;
      }
      if (prefs.multiBotCount != null) {
        _multiBotCount = prefs.multiBotCount!.clamp(0, widget.quota.maxBots.clamp(0, 20));
      } else {
        _multiBotCount = _multiBotCount.clamp(0, widget.quota.maxBots.clamp(0, 20));
      }
      if (prefs.botMinPace != null) {
        _botMinPace = prefs.botMinPace!.clamp(kBotPaceMinSeconds, kBotPaceMaxSeconds);
      }
      if (prefs.botMaxPace != null) {
        _botMaxPace = prefs.botMaxPace!.clamp(kBotPaceMinSeconds, kBotPaceMaxSeconds);
      }
      if (prefs.requireApproval != null) {
        _requireApproval = prefs.requireApproval!;
      }
      if (prefs.friendsOnly != null) {
        _multiFriendsOnly = prefs.friendsOnly!;
      }
      if (prefs.invitees != null) {
        final maxInv = (_maxParticipants - (widget.quota.isUserAdmin ? 0 : 1)).clamp(0, 100);
        _multiInvitees = prefs.invitees!
            .take(maxInv)
            .map((e) => e.toSelected())
            .toList();
      }
    }
  }

  RoomCreationModePrefs _buildCurrentModePrefs() {
    final mode = _gameMode;
    final parsedDist = int.tryParse(_distanceController.text.trim());
    final effectiveDist = parsedDist ?? _targetDistance;
    return RoomCreationModePrefs(
      roomTitle: _titleController.text.trim(),
      targetDistance: effectiveDist,
      sceneryName: _selectedScenery.name,
      soloStartMode: mode == PrivateGameMode.solo ? _soloStartMode : null,
      botMaxPace: (mode == PrivateGameMode.botDuel || mode == PrivateGameMode.multi)
          ? _botMaxPace
          : null,
      isCustomBotPace: mode == PrivateGameMode.botDuel ? _isCustomBotPace : null,
      coachModeEnabled: mode == PrivateGameMode.botDuel ? _coachModeEnabled : null,
      coachModeType: mode == PrivateGameMode.botDuel ? _coachModeType : null,
      selectedCoachPlanId: mode == PrivateGameMode.botDuel ? _selectedCoachPlanId : null,
      duelTargetLogin: mode == PrivateGameMode.duel1v1 ? _duelTargetController.text.trim() : null,
      duelSlotStartIso: mode == PrivateGameMode.duel1v1 ? _duelSlotStart.toUtc().toIso8601String() : null,
      duelDurationMinutes: mode == PrivateGameMode.duel1v1 ? _duelDurationMinutes : null,
      duelFilterLeague: mode == PrivateGameMode.duel1v1 ? _duelFilterLeague : null,
      duelFilterGender: mode == PrivateGameMode.duel1v1 ? _duelFilterGender : null,
      selectedTimezone: (mode == PrivateGameMode.duel1v1 || mode == PrivateGameMode.multi)
          ? _selectedTimezone
          : null,
      maxParticipants: mode == PrivateGameMode.multi ? _maxParticipants : null,
      startMode: mode == PrivateGameMode.multi ? _startMode : null,
      scheduledDateTimeIso: mode == PrivateGameMode.multi ? _scheduledDateTime.toUtc().toIso8601String() : null,
      multiBotCount: mode == PrivateGameMode.multi ? _multiBotCount : null,
      botMinPace: mode == PrivateGameMode.multi ? _botMinPace : null,
      requireApproval: mode == PrivateGameMode.multi ? _requireApproval : null,
      invitees: mode == PrivateGameMode.multi
          ? _multiInvitees.map(SavedInviteeEntry.fromSelected).toList()
          : null,
      friendsOnly: mode == PrivateGameMode.duel1v1
          ? _duelFindFriendsOnly
          : (mode == PrivateGameMode.multi ? _multiFriendsOnly : null),
    );
  }

  Future<void> _saveCurrentModePrefs() async {
    final mode = _gameMode;
    final prefs = _buildCurrentModePrefs();
    final updatedModes = Map<String, RoomCreationModePrefs>.from(_prefsStore?.modes ?? {})
      ..[mode.apiValue] = prefs;
    _prefsStore = RoomCreationPrefsStore(
      lastGameModeApiValue: mode.apiValue,
      modes: updatedModes,
    );
    await ref.read(roomCreationPrefsRepositoryProvider).saveModePrefs(
          widget.user.id,
          mode.apiValue,
          prefs,
        );
  }

  Future<void> _saveAsFavorite() async {
    final i18n = ref.read(i18nProvider.notifier);
    setState(() {
      _errorMessage = null;
      _errorSuggestsUpgrade = false;
    });

    final parsedDist = int.tryParse(_distanceController.text.trim());
    if (parsedDist != null) {
      _targetDistance = parsedDist;
    }
    if (_targetDistance < 100) {
      _rejectWithOffer(i18n.t('room_create_min_distance'), suggestUpgrade: false);
      return;
    }
    if (_gameMode == PrivateGameMode.duel1v1 &&
        _duelTargetController.text.trim().isEmpty) {
      _rejectWithOffer(
        i18n.t('room_create_duel_target_required'),
        suggestUpgrade: false,
      );
      return;
    }
    if (_gameMode == PrivateGameMode.botDuel &&
        _coachModeEnabled &&
        _coachModeType == 'plan' &&
        (_selectedCoachPlanId == null || _selectedCoachPlanId!.isEmpty)) {
      _rejectWithOffer(i18n.t('room_create_select_plan'), suggestUpgrade: false);
      return;
    }

    final prefs = _buildCurrentModePrefs();
    int? savedHour;
    int? savedMinute;
    if (_gameMode == PrivateGameMode.duel1v1) {
      savedHour = _duelSlotStart.hour;
      savedMinute = _duelSlotStart.minute;
    } else if (_gameMode == PrivateGameMode.multi && _startMode == 'scheduled') {
      savedHour = _scheduledDateTime.hour;
      savedMinute = _scheduledDateTime.minute;
    }

    final favorite = FavoritePrivateChallenge(
      gameModeApiValue: _gameMode.apiValue,
      prefs: prefs,
      savedTimeHour: savedHour,
      savedTimeMinute: savedMinute,
      savedAtIso: DateTime.now().toUtc().toIso8601String(),
    );

    await ref
        .read(favoritePrivateChallengeProvider.notifier)
        .saveFavorite(widget.user.id, favorite);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(i18n.t('room_favorite_saved_toast')),
        backgroundColor: const Color(0xFFD97706),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  void didUpdateWidget(covariant CreateRoomTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quota != widget.quota) {
      _maxParticipants = _maxParticipants.clamp(2, widget.quota.maxParticipants.clamp(2, 100));
      _multiBotCount = _multiBotCount.clamp(0, widget.quota.maxBots.clamp(0, 20));
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _distanceController.dispose();
    _customBotPaceController.dispose();
    _duelTargetController.dispose();
    super.dispose();
  }

  String _extractError(Object e, I18nNotifier i18n) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map) {
        final msg = data['error'] ?? data['message'];
        if (msg != null && msg.toString().trim().isNotEmpty) {
          return msg.toString().trim();
        }
      }
    }
    return e.toString().replaceAll('Exception:', '').trim().isEmpty
        ? i18n.t('room_create_error_generic')
        : e.toString().replaceAll('Exception:', '').trim();
  }

  bool _isQuotaOrOfferException(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map) {
        final code = (data['code'] ?? '').toString().toUpperCase();
        if (const {
          'SUBSCRIBER_REQUIRED',
          'CONCURRENT_ROOM_LIMIT_REACHED',
          'WEEKLY_ROOM_LIMIT_REACHED',
          'DISTANCE_LIMIT_EXCEEDED',
          'MAX_PARTICIPANTS_EXCEEDED',
          'BOT_LIMIT_EXCEEDED',
          'DUEL_NOT_ALLOWED',
        }.contains(code)) {
          return true;
        }
      }
      if (e.response?.statusCode == 403) return true;
    }
    return false;
  }

  void _rejectWithOffer(String message, {bool suggestUpgrade = true}) {
    setState(() {
      _errorMessage = message;
      _errorSuggestsUpgrade = suggestUpgrade && widget.quota.canUpgrade;
    });
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return null;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _searchAvailablePlayers() async {
    setState(() {
      _isSearchingPlayers = true;
      _errorMessage = null;
    });
    try {
      final slotStartIso = _duelSlotStart.toUtc().toIso8601String();
      final slotEndIso = _duelSlotStart
          .add(Duration(minutes: _duelDurationMinutes))
          .toUtc()
          .toIso8601String();
      final res = await ref.read(apiClientProvider).getAvailableDuelPlayers(
            slotStart: slotStartIso,
            slotEnd: slotEndIso,
            durationMinutes: _duelDurationMinutes,
            requesterId: widget.user.id,
            league: _duelFilterLeague,
            gender: _duelFilterGender,
            friendsOnly: _duelFindFriendsOnly,
          );
      final data = res.data;
      final list = <AvailableDuelPlayerModel>[];
      if (data is Map && data['players'] is List) {
        for (final item in data['players'] as List) {
          if (item is Map) {
            list.add(AvailableDuelPlayerModel.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      }
      if (mounted) {
        setState(() {
          _availablePlayers = list;
          _hasSearchedPlayers = true;
          _isSearchingPlayers = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSearchingPlayers = false;
          _errorMessage = _extractError(e, ref.read(i18nProvider.notifier));
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final i18n = ref.read(i18nProvider.notifier);

    setState(() {
      _errorMessage = null;
      _errorSuggestsUpgrade = false;
    });

    final parsedDist = int.tryParse(_distanceController.text.trim());
    if (parsedDist != null) {
      _targetDistance = parsedDist;
    }

    // 1. Contrôle des quotas de salons déjà créés (simultanés & hebdo) pour TOUS les modes
    if (widget.quota.isConcurrentReached) {
      _rejectWithOffer(i18n.t('room_create_concurrent_limit', {
        'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
        'max': widget.quota.concurrent.max,
      }));
      return;
    }
    if (widget.quota.isWeeklyReached) {
      _rejectWithOffer(i18n.t('room_create_weekly_limit', {
        'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
        'max': widget.quota.weekly.max,
      }));
      return;
    }

    // 2. Contrôle strict de la distance selon l'offre sur TOUS les modes (sans troncature silencieuse)
    if (_targetDistance < 100) {
      _rejectWithOffer(
        i18n.t('room_create_min_distance'),
        suggestUpgrade: false,
      );
      return;
    }
    if (!widget.quota.isUserAdmin && _targetDistance > widget.quota.maxDistance) {
      _rejectWithOffer(i18n.t('room_create_distance_exceeded', {
        'distance': _targetDistance,
        'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
        'maxDistance': widget.quota.maxDistance,
      }));
      return;
    }

    // Duel 1v1 flow
    if (_gameMode == PrivateGameMode.duel1v1) {
      if (!widget.quota.isUserAdmin && !widget.quota.canCreateDuel1v1) {
        _rejectWithOffer(i18n.t('room_create_duel_not_allowed', {
          'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
        }));
        return;
      }
      final rawTarget = _duelTargetController.text.trim();
      final target = rawTarget.contains('@') && rawTarget.contains('.')
          ? rawTarget
          : rawTarget.replaceFirst(RegExp(r'^@+'), '').trim();
      if (target.isEmpty) {
        _rejectWithOffer(
          i18n.t('room_create_duel_target_required'),
          suggestUpgrade: false,
        );
        return;
      }
      setState(() => _isSubmitting = true);
      try {
        final slotStartIso = _duelSlotStart.toUtc().toIso8601String();
        final slotEndIso = _duelSlotStart
            .add(Duration(minutes: _duelDurationMinutes))
            .toUtc()
            .toIso8601String();
        final res = await ref.read(apiClientProvider).createDuelChallenge({
          'challengerId': widget.user.id,
          'challengedLogin': target,
          'slotStart': slotStartIso,
          'slotEnd': slotEndIso,
          'durationMinutes': _duelDurationMinutes,
          'targetDistance': _targetDistance,
          'timezone': _selectedTimezone,
          'scenery': _canSelectScenery ? _selectedScenery.name : Regatta3DScenery.nature.name,
          if (_titleController.text.trim().isNotEmpty) 'title': _titleController.text.trim(),
        });
        if (!mounted) return;
        await _saveCurrentModePrefs();
        if (!mounted) return;
        setState(() => _isSubmitting = false);
        final msg = (res.data is Map ? res.data['message'] : null)?.toString() ??
            i18n.t('room_create_duel_sent');
        widget.onDuelCreated(msg);
      } catch (e) {
        if (mounted) {
          setState(() {
            _isSubmitting = false;
            _errorMessage = _extractError(e, i18n);
            _errorSuggestsUpgrade = _isQuotaOrOfferException(e) && widget.quota.canUpgrade;
          });
        }
      }
      return;
    }

    // 3. Contrôles Multi-joueurs (accès abonné + participants + bots)
    if (_gameMode == PrivateGameMode.multi) {
      if (!widget.quota.hasSubscriberRights) {
        _rejectWithOffer(i18n.t('room_create_multi_subscriber_only'));
        return;
      }
      if (!widget.quota.isUserAdmin && _maxParticipants > widget.quota.maxParticipants) {
        _rejectWithOffer(i18n.t('room_create_max_participants_exceeded', {
          'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
          'max': widget.quota.maxParticipants,
        }));
        return;
      }
      if (!widget.quota.isUserAdmin && _multiBotCount > widget.quota.maxBots) {
        _rejectWithOffer(i18n.t('room_create_max_bots_exceeded', {
          'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
          'max': widget.quota.maxBots,
        }));
        return;
      }
    }

    final rawTitle = _titleController.text.trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (_gameMode == PrivateGameMode.solo
            ? i18n.t('room_default_solo_dist', {'distance': _targetDistance})
            : _gameMode == PrivateGameMode.botDuel
                ? i18n.t('room_default_bot_duel_dist', {'distance': _targetDistance})
                : i18n.t('room_default_name_dist', {'distance': _targetDistance}));

    if (_gameMode == PrivateGameMode.botDuel && !_coachModeEnabled && _isCustomBotPace && _botPaceError != null) {
      _rejectWithOffer(_botPaceError!, suggestUpgrade: false);
      return;
    }
    if (_gameMode == PrivateGameMode.botDuel && _coachModeEnabled) {
      if (!_isClubEliteOrAdmin) {
        _rejectWithOffer(
          i18n.t('room_create_coach_subscriber_only'),
          suggestUpgrade: true,
        );
        return;
      }
      if (_coachModeType == 'ghost' && (_ghostPr == null || !_ghostPr!.found)) {
        _rejectWithOffer(
          i18n.t('room_create_no_pr_found', {'distance': _targetDistance}),
          suggestUpgrade: false,
        );
        return;
      }
      if (_coachModeType == 'plan' && (_selectedCoachPlanId == null || _selectedCoachPlanId!.isEmpty)) {
        _rejectWithOffer(
          i18n.t('room_create_select_plan'),
          suggestUpgrade: false,
        );
        return;
      }
    }

    final clampedDist = _targetDistance.clamp(
      100,
      widget.quota.isUserAdmin ? 100000 : widget.quota.maxDistance,
    );
    final maxP = _gameMode == PrivateGameMode.solo
        ? 1
        : _gameMode == PrivateGameMode.botDuel
            ? 2
            : _maxParticipants.clamp(2, widget.quota.maxParticipants);

    final isSolo = _gameMode == PrivateGameMode.solo;
    final isBotDuel = _gameMode == PrivateGameMode.botDuel;

    setState(() => _isSubmitting = true);
    try {
      final ensuredToken = await ref
          .read(authControllerProvider.notifier)
          .ensureDeviceToken(guestName: widget.user.displayPseudo);
      final devToken = ensuredToken.isNotEmpty
          ? ensuredToken
          : (widget.user.deviceToken ?? '');

      final payload = <String, dynamic>{
        'title': title,
        'targetDistance': clampedDist,
        'maxParticipants': maxP,
        'hostUserId': widget.user.id,
        'hostUserName': widget.user.displayPseudo,
        if (devToken.isNotEmpty) 'deviceToken': devToken,
        'startMode': _gameMode == PrivateGameMode.multi ? _startMode : 'manual',
        if (_gameMode == PrivateGameMode.multi && _startMode == 'scheduled') ...{
          'scheduledStartTime': _scheduledDateTime.toUtc().toIso8601String(),
          'timezone': _selectedTimezone,
        },
        'botCount': isBotDuel
            ? 1
            : (_gameMode == PrivateGameMode.multi
                ? _multiBotCount.clamp(0, widget.quota.maxBots)
                : 0),
        if (!isBotDuel) 'botMinPace': _botMinPace,
        'botMaxPace': isBotDuel
            ? _botMaxPace.clamp(kBotPaceMinSeconds, kBotPaceMaxSeconds)
            : _botMaxPace,
        'requireApproval': _gameMode == PrivateGameMode.multi ? _requireApproval : false,
        if (_gameMode == PrivateGameMode.multi && _multiInvitees.isNotEmpty)
          'invitees': _multiInvitees.map((e) => e.value).toList(),
        if (isSolo || isBotDuel)
          'botStartMode': isSolo ? _soloStartMode : 'first_stroke',
        'isBotDuel': isBotDuel,
        if (isBotDuel && _coachModeEnabled) 'coachMode': _coachModeType,
        if (isBotDuel && _coachModeEnabled && _coachModeType == 'plan' && _selectedCoachPlanId != null)
          'coachPlanId': _selectedCoachPlanId,
        'isDuel1v1': false,
        'isSolo': isSolo,
        'adminAsSpectator': false,
        'hostParticipates': true,
        'gameMode': _gameMode.apiValue,
        'mode': _gameMode.apiValue,
        'scenery': _canSelectScenery ? _selectedScenery.name : Regatta3DScenery.nature.name,
      };

      final res = await ref.read(apiClientProvider).createPrivateRace(payload);
      if (!mounted) return;
      if (res.data is Map) {
        final created = PrivateRoomSummary.fromJson(
          Map<String, dynamic>.from(res.data as Map),
        );
        await _saveCurrentModePrefs();
        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          if (_multiInvitees.isNotEmpty) {
            _multiInvitees = [];
          }
        });
        widget.onRoomCreated(created);
      } else {
        setState(() => _isSubmitting = false);
        throw Exception(i18n.t('room_create_invalid_response'));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = _extractError(e, i18n);
          _errorSuggestsUpgrade = _isQuotaOrOfferException(e) && widget.quota.canUpgrade;
        });
      }
    }
  }

  Widget _buildUpgradeButton(String lang, I18nNotifier i18n, {String? label}) {
    return OutlinedButton.icon(
      onPressed: () => openWebPlatform(context, lang: lang),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.amberAccent,
        side: const BorderSide(color: Colors.amberAccent),
      ),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(label ?? i18n.t('room_create_view_plans_web')),
    );
  }

  Widget _buildQuotaLimitAlert(String lang, I18nNotifier i18n) {
    final isConc = widget.quota.isConcurrentReached;
    final msg = isConc
        ? i18n.t('room_create_quota_concurrent_alert', {
            'current': widget.quota.concurrent.current,
            'max': widget.quota.concurrent.max,
            'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
          })
        : i18n.t('room_create_quota_weekly_alert', {
            'current': widget.quota.weekly.current,
            'max': widget.quota.weekly.max,
            'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
          });

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amberAccent.withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  i18n.t('room_create_quota_reached_title'),
                  style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(msg, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          if (widget.quota.canUpgrade) ...[
            const SizedBox(height: 8),
            _buildUpgradeButton(lang, i18n, label: i18n.t('room_create_upgrade_web')),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final savedFavorite = ref.watch(favoritePrivateChallengeProvider);
    final isQuotaBlocked = widget.quota.isConcurrentReached || widget.quota.isWeeklyReached;
    final currentPrefs = _buildCurrentModePrefs();
    final currentTimeHour = _gameMode == PrivateGameMode.duel1v1
        ? _duelSlotStart.hour
        : (_gameMode == PrivateGameMode.multi && _startMode == 'scheduled'
            ? _scheduledDateTime.hour
            : null);
    final currentTimeMinute = _gameMode == PrivateGameMode.duel1v1
        ? _duelSlotStart.minute
        : (_gameMode == PrivateGameMode.multi && _startMode == 'scheduled'
            ? _scheduledDateTime.minute
            : null);
    final isCurrentFavorite = savedFavorite != null &&
        savedFavorite.matchesConfig(
          _gameMode,
          currentPrefs,
          hour: currentTimeHour,
          minute: currentTimeMinute,
        );

    final isCompactLandscape = MediaQuery.of(context).size.height < 520;

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                isCompactLandscape ? 8 : 12,
                16,
                isCompactLandscape ? 8 : 12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildQuotaBanner(i18n),
                  if (isQuotaBlocked) ...[
                    const SizedBox(height: 10),
                    _buildQuotaLimitAlert(lang, i18n),
                  ],
                  const SizedBox(height: 12),

                  Text(
                    i18n.t('room_create_step_1_mode'),
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildModeSelector(i18n),
                  const SizedBox(height: 12),

                  if (_gameMode == PrivateGameMode.multi && !widget.quota.hasSubscriberRights) ...[
                    _buildSubscriptionGateCard(lang, i18n),
                    const SizedBox(height: 12),
                  ],

                  Text(
                    i18n.t('room_create_step_2_settings'),
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildCommonFields(lang, i18n),
                  const SizedBox(height: 12),

                  _buildScenerySelector(i18n),
                  const SizedBox(height: 12),

                  if (_gameMode == PrivateGameMode.solo) _buildSoloOptions(i18n),
                  if (_gameMode == PrivateGameMode.botDuel) _buildBotDuelOptions(i18n),
                  if (_gameMode == PrivateGameMode.duel1v1) _buildDuel1v1Options(i18n),
                  if (_gameMode == PrivateGameMode.multi) _buildMultiOptions(lang, i18n),

                  if (_errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.red.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.red.withOpacity(0.5)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _errorMessage!,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                          ),
                          if (_errorSuggestsUpgrade && widget.quota.canUpgrade) ...[
                            const SizedBox(height: 8),
                            _buildUpgradeButton(
                              lang,
                              i18n,
                              label: i18n.t('room_create_upgrade_web'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(
              16,
              isCompactLandscape ? 6 : 10,
              16,
              isCompactLandscape ? 6 : 12,
            ),
            decoration: const BoxDecoration(
              color: Color(0xFF0F141E),
              border: Border(top: BorderSide(color: Colors.white10)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isSubmitting ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.cyan,
                      foregroundColor: AppColors.background,
                      padding: EdgeInsets.symmetric(vertical: isCompactLandscape ? 9 : 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: _isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.background),
                          )
                        : Icon(_gameMode == PrivateGameMode.duel1v1 ? Icons.send : Icons.add_circle_outline),
                    label: Text(
                      _isSubmitting
                          ? i18n.t('room_create_creating')
                          : _gameMode == PrivateGameMode.duel1v1
                              ? i18n.t('room_create_send_duel')
                              : i18n.t('room_create_submit_room'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Tooltip(
                  message: i18n.t('room_favorite_btn_tooltip'),
                  child: OutlinedButton.icon(
                    key: const Key('create_room_favorite_btn'),
                    onPressed: _isSubmitting ? null : _saveAsFavorite,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.yellow,
                      backgroundColor: isCurrentFavorite
                          ? AppColors.yellow.withOpacity(0.18)
                          : const Color(0xFF161E2E),
                      side: BorderSide(
                        color: isCurrentFavorite
                            ? AppColors.yellow
                            : AppColors.yellow.withOpacity(0.55),
                        width: isCurrentFavorite ? 1.6 : 1.1,
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: isCompactLandscape ? 10 : 12,
                        vertical: isCompactLandscape ? 9 : 14,
                      ),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: Icon(
                      isCurrentFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 20,
                      color: AppColors.yellow,
                    ),
                    label: Text(
                      i18n.t('room_favorite_btn_label'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuotaBanner(I18nNotifier i18n) {
    final q = widget.quota;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.cyan.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        q.isUserAdmin ? i18n.t('room_badge_admin') : q.localizedTierName((k) => i18n.t(k)).toUpperCase(),
                        style: const TextStyle(
                          color: AppColors.cyan,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      i18n.t('room_max_distance', {'distance': q.maxDistance}),
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  i18n.t('room_create_quota_banner_stats', {
                    'cCurrent': q.concurrent.current,
                    'cMax': q.concurrent.max,
                    'wCurrent': q.weekly.current,
                    'wMax': q.weekly.max,
                  }),
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: widget.isLoadingQuota ? null : widget.onRefreshQuota,
            icon: widget.isLoadingQuota
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.cyan),
                  )
                : const Icon(Icons.refresh, color: AppColors.cyan, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildModeSelector(I18nNotifier i18n) {
    final modes = [
      (
        mode: PrivateGameMode.solo,
        icon: Icons.person,
        label: i18n.t('room_create_mode_solo'),
        sub: i18n.t('room_create_mode_solo_sub'),
        locked: false,
      ),
      (
        mode: PrivateGameMode.botDuel,
        icon: Icons.smart_toy,
        label: i18n.t('room_create_mode_bot'),
        sub: i18n.t('room_create_mode_bot_sub'),
        locked: false,
      ),
      (
        mode: PrivateGameMode.duel1v1,
        icon: Icons.sports_mma,
        label: i18n.t('room_mode_duel_1v1'),
        sub: i18n.t('room_create_mode_duel_sub'),
        locked: !widget.quota.isUserAdmin && !widget.quota.canCreateDuel1v1,
      ),
      (
        mode: PrivateGameMode.multi,
        icon: Icons.groups,
        label: i18n.t('room_create_mode_multi'),
        sub: i18n.t('room_create_mode_multi_sub', {'max': widget.quota.maxParticipants}),
        locked: !widget.quota.hasSubscriberRights,
      ),
    ];

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: _buildModeCard(modes[0])),
            const SizedBox(width: 8),
            Expanded(child: _buildModeCard(modes[1])),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _buildModeCard(modes[2])),
            const SizedBox(width: 8),
            Expanded(child: _buildModeCard(modes[3])),
          ],
        ),
      ],
    );
  }

  Widget _buildModeCard(
    ({PrivateGameMode mode, IconData icon, String label, String sub, bool locked}) m,
  ) {
    final selected = _gameMode == m.mode;
    return InkWell(
      onTap: () => setState(() {
        _gameMode = m.mode;
        _applyModePrefs(m.mode);
      }),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.cyan.withOpacity(0.16) : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.cyan : Colors.white12,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              m.icon,
              color: selected ? AppColors.cyan : Colors.white60,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          m.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.w800,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      if (m.locked) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.lock, size: 12, color: Colors.amberAccent),
                      ],
                    ],
                  ),
                  Text(
                    m.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 10),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubscriptionGateCard(String lang, I18nNotifier i18n) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amberAccent.withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t('room_create_multi_gate_title'),
            style: const TextStyle(
              color: Colors.amberAccent,
              fontWeight: FontWeight.w800,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            i18n.t('room_create_multi_gate_desc', {'tier': widget.quota.localizedTierName((k) => i18n.t(k))}),
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 8),
          _buildUpgradeButton(lang, i18n),
        ],
      ),
    );
  }

  Widget _buildCommonFields(String lang, I18nNotifier i18n) {
    final presets = [500, 1000, 2000, 5000, 10000]
        .where((d) => widget.quota.isUserAdmin || d <= widget.quota.maxDistance)
        .toList();
    final isDistExceeded = !widget.quota.isUserAdmin && _targetDistance > widget.quota.maxDistance;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _titleController,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: i18n.t('room_create_room_title_label'),
              hintText: i18n.t('room_create_room_title_hint'),
              labelStyle: const TextStyle(color: Colors.white60),
              hintStyle: const TextStyle(color: Colors.white30),
              filled: true,
              fillColor: AppColors.background,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          if (!(_gameMode == PrivateGameMode.botDuel && _coachModeEnabled && _coachModeType == 'plan')) ...[
            const SizedBox(height: 12),
            Text(
              i18n.t('room_create_target_distance'),
              style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: presets.map((d) {
                final selected = _targetDistance == d;
                return ChoiceChip(
                  label: Text('${d}m'),
                  selected: selected,
                  selectedColor: AppColors.cyan,
                  labelStyle: TextStyle(
                    color: selected ? AppColors.background : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) {
                    setState(() {
                      _targetDistance = d;
                      _distanceController.text = '$d';
                    });
                    if (_gameMode == PrivateGameMode.botDuel && _coachModeEnabled && _coachModeType == 'ghost') {
                      _loadGhostPr();
                    }
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _distanceController,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: i18n.t('room_create_custom_distance', {'max': widget.quota.maxDistance}),
                labelStyle: const TextStyle(color: Colors.white60, fontSize: 12),
                filled: true,
                fillColor: AppColors.background,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                suffixText: 'm',
              ),
              onChanged: (v) {
                final parsed = int.tryParse(v.trim());
                if (parsed != null && parsed >= 100) {
                  setState(() => _targetDistance = parsed);
                  if (_gameMode == PrivateGameMode.botDuel && _coachModeEnabled && _coachModeType == 'ghost') {
                    _loadGhostPr();
                  }
                }
              },
            ),
          ],
          if (isDistExceeded) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amberAccent.withOpacity(0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    i18n.t('room_create_max_dist_plan', {
                      'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
                      'max': widget.quota.maxDistance,
                    }),
                    style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  if (widget.quota.canUpgrade) ...[
                    const SizedBox(height: 6),
                    _buildUpgradeButton(lang, i18n, label: i18n.t('room_create_unlock_distance')),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSoloOptions(I18nNotifier i18n) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t('room_create_start_trigger'),
            style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: Text(i18n.t('room_create_first_stroke')),
                  selected: _soloStartMode == 'first_stroke',
                  selectedColor: AppColors.cyan,
                  labelStyle: TextStyle(
                    color: _soloStartMode == 'first_stroke' ? AppColors.background : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) => setState(() => _soloStartMode = 'first_stroke'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: Text(i18n.t('room_create_countdown')),
                  selected: _soloStartMode == 'countdown',
                  selectedColor: AppColors.cyan,
                  labelStyle: TextStyle(
                    color: _soloStartMode == 'countdown' ? AppColors.background : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) => setState(() => _soloStartMode = 'countdown'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _loadGhostPr() async {
    if (!_isClubEliteOrAdmin) return;
    setState(() => _loadingGhostPr = true);
    try {
      final res = await ref.read(apiClientProvider).getGhostPersonalRecord(_targetDistance);
      if (!mounted) return;
      final data = res.data is Map ? Map<String, dynamic>.from(res.data) : <String, dynamic>{};
      setState(() {
        _ghostPr = GhostPrResult.fromJson(data);
        _loadingGhostPr = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ghostPr = GhostPrResult(found: false, targetDistance: _targetDistance);
        _loadingGhostPr = false;
      });
    }
  }

  Future<void> _loadCoachPlans() async {
    if (!_isClubEliteOrAdmin) return;
    setState(() => _loadingCoachPlans = true);
    try {
      final res = await ref.read(apiClientProvider).getCoachPlans();
      if (!mounted) return;
      final raw = res.data is Map ? res.data['plans'] : null;
      final list = raw is List
          ? raw.whereType<Map>().map((e) => CoachPlan.fromJson(Map<String, dynamic>.from(e))).toList()
          : <CoachPlan>[];
      setState(() {
        _coachPlans = list;
        if (_coachPlans.isNotEmpty &&
            (_selectedCoachPlanId == null || !_coachPlans.any((p) => p.id == _selectedCoachPlanId))) {
          _selectedCoachPlanId = _coachPlans.first.id;
        }
        _loadingCoachPlans = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCoachPlans = false);
    }
  }

  Future<void> _openPlanEditor({CoachPlan? existing}) async {
    final saved = await showDialog<CoachPlan>(
      context: context,
      builder: (_) => CoachPlanEditorDialog(initialPlan: existing),
    );
    if (saved != null) {
      if (saved.id != null) {
        setState(() => _selectedCoachPlanId = saved.id);
      }
      await _loadCoachPlans();
    }
  }

  Future<void> _deleteCoachPlan(String planId) async {
    try {
      await ref.read(apiClientProvider).deleteCoachPlan(planId);
      if (_selectedCoachPlanId == planId) {
        _selectedCoachPlanId = null;
      }
      await _loadCoachPlans();
    } catch (_) {}
  }

  String _formatDurationShort(int totalSec) {
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    return m > 0 ? '${m}m${s > 0 ? s.toString().padLeft(2, '0') + 's' : ''}' : '${s}s';
  }

  Widget _buildBotDuelOptions(I18nNotifier i18n) {
    final lang = ref.read(i18nProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Carte Mode Coach (Club / Élite)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.cyan.withOpacity(0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cyan.withOpacity(0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('🎓 ', style: TextStyle(fontSize: 16)),
                  Text(
                    i18n.t('room_create_coach_mode'),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.amberAccent.withOpacity(0.45)),
                    ),
                    child: Text(
                      i18n.t('acct_sub_elite_title'),
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const Spacer(),
                  if (_isClubEliteOrAdmin)
                    Switch(
                      value: _coachModeEnabled,
                      activeColor: AppColors.cyan,
                      onChanged: (val) {
                        setState(() => _coachModeEnabled = val);
                        if (val) {
                          if (_coachModeType == 'ghost') {
                            _loadGhostPr();
                          } else {
                            _loadCoachPlans();
                          }
                        }
                      },
                    )
                  else
                    const Icon(Icons.lock_outline, color: Colors.amberAccent, size: 20),
                ],
              ),
              if (!_isClubEliteOrAdmin) ...[
                const SizedBox(height: 6),
                Text(
                  i18n.t('room_create_coach_promo'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 8),
                _buildUpgradeButton(
                  lang,
                  i18n,
                  label: i18n.t('room_create_unlock_club_elite'),
                ),
              ] else if (_coachModeEnabled) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(i18n.t('room_create_my_ghost_pr')),
                      selected: _coachModeType == 'ghost',
                      selectedColor: AppColors.cyan,
                      labelStyle: TextStyle(
                        color: _coachModeType == 'ghost' ? AppColors.background : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                      onSelected: (_) {
                        setState(() => _coachModeType = 'ghost');
                        _loadGhostPr();
                      },
                    ),
                    ChoiceChip(
                      label: Text(i18n.t('room_create_training_plan')),
                      selected: _coachModeType == 'plan',
                      selectedColor: AppColors.cyan,
                      labelStyle: TextStyle(
                        color: _coachModeType == 'plan' ? AppColors.background : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                      onSelected: (_) {
                        setState(() => _coachModeType = 'plan');
                        _loadCoachPlans();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_coachModeType == 'ghost') ...[
                  if (_loadingGhostPr)
                    const LinearProgressIndicator(color: AppColors.cyan)
                  else if (_ghostPr != null && _ghostPr!.found && _ghostPr!.bestPaceSec != null)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.greenAccent.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.greenAccent.withOpacity(0.4)),
                      ),
                      child: Text(
                        i18n.t('room_create_ghost_pr_found', {
                          'distance': _targetDistance,
                          'pace': formatPaceSeconds(_ghostPr!.bestPaceSec!),
                        }),
                        style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    )
                  else
                    Text(
                      i18n.t('room_create_no_pr_found', {'distance': _targetDistance}),
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                ] else ...[
                  Text(
                    i18n.t('room_create_free_distance_note'),
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${i18n.t('room_create_my_plans')} (${_coachPlans.length}/10)',
                        style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      TextButton.icon(
                        onPressed: _coachPlans.length >= 10 ? null : () => _openPlanEditor(),
                        icon: const Icon(Icons.add, size: 16, color: AppColors.cyan),
                        label: Text(i18n.t('room_create_new_plan'), style: const TextStyle(color: AppColors.cyan)),
                      ),
                    ],
                  ),
                  if (_loadingCoachPlans)
                    const LinearProgressIndicator(color: AppColors.cyan)
                  else if (_coachPlans.isEmpty)
                    Text(
                      i18n.t('room_create_no_saved_plans'),
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    )
                  else
                    ..._coachPlans.map((p) {
                      final selected = _selectedCoachPlanId == p.id;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedCoachPlanId = p.id),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: selected ? AppColors.cyan.withOpacity(0.14) : AppColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: selected ? AppColors.cyan : Colors.white12),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(p.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                                    Text(
                                      '~${_formatDurationShort(p.estimatedDurationSec)} · ~${p.estimatedDistanceM}m · ${i18n.t('room_blocks_count', {'count': p.blocks.length})}',
                                      style: const TextStyle(color: Colors.white60, fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.white70),
                                onPressed: () => _openPlanEditor(existing: p),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                                onPressed: p.id != null ? () => _deleteCoachPlan(p.id!) : null,
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ],
            ],
          ),
        ),
        if (!_coachModeEnabled) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  i18n.t('room_create_bot_pace_title'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...kBotPacePresets.map((p) {
                      final selected = !_isCustomBotPace && _botMaxPace == p.paceSeconds;
                      final paceLabel = i18n.t('room_create_pace_${p.paceSeconds}');
                      return ChoiceChip(
                        label: Text('$paceLabel (${p.timeLabel})'),
                        selected: selected,
                        selectedColor: AppColors.cyan,
                        labelStyle: TextStyle(
                          color: selected ? AppColors.background : Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                        onSelected: (_) => setState(() {
                          _isCustomBotPace = false;
                          _botPaceError = null;
                          _botMaxPace = p.paceSeconds;
                        }),
                      );
                    }),
                    ChoiceChip(
                      label: Text(i18n.t('room_create_custom_pace')),
                      selected: _isCustomBotPace,
                      selectedColor: AppColors.cyan,
                      labelStyle: TextStyle(
                        color: _isCustomBotPace ? AppColors.background : Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                      onSelected: (_) => setState(() {
                        _isCustomBotPace = true;
                        _customBotPaceController.text = formatPaceSeconds(_botMaxPace);
                        _botPaceError = null;
                      }),
                    ),
                  ],
                ),
                if (_isCustomBotPace) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _customBotPaceController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: i18n.t('room_create_custom_pace_label'),
                      errorText: _botPaceError,
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (v) {
                      final p = parsePaceText(v);
                      setState(() {
                        if (p == null || p < kBotPaceMinSeconds || p > kBotPaceMaxSeconds) {
                          _botPaceError = i18n.t('room_create_custom_pace_error');
                        } else {
                          _botPaceError = null;
                          _botMaxPace = p;
                        }
                      });
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDuel1v1Options(I18nNotifier i18n) {
    final df = DateFormat('dd/MM/yyyy HH:mm');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _duelTargetController,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: i18n.t('room_create_duel_opponent_label'),
              hintText: i18n.t('room_create_duel_opponent_hint'),
              labelStyle: const TextStyle(color: Colors.white60),
              hintStyle: const TextStyle(color: Colors.white30),
              filled: true,
              fillColor: AppColors.background,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_today, color: AppColors.cyan),
            title: Text(
              i18n.t('room_create_duel_slot'),
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            subtitle: Text(
              df.format(_duelSlotStart),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
            trailing: TextButton(
              onPressed: () async {
                final picked = await _pickDateTime(_duelSlotStart);
                if (picked != null) setState(() => _duelSlotStart = picked);
              },
              child: Text(i18n.t('room_create_edit')),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            i18n.t('room_create_slot_duration'),
            style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [30, 45, 60, 90].map((m) {
              final sel = _duelDurationMinutes == m;
              return ChoiceChip(
                label: Text('${m}m'),
                selected: sel,
                selectedColor: AppColors.cyan,
                labelStyle: TextStyle(
                  color: sel ? AppColors.background : Colors.white,
                  fontWeight: FontWeight.w700,
                ),
                onSelected: (_) => setState(() => _duelDurationMinutes = m),
              );
            }).toList(),
          ),
          const Divider(color: Colors.white12, height: 24),
          Text(
            i18n.t('room_create_find_opponent'),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: SizedBox(
                    width: double.infinity,
                    child: Text(
                      i18n.t('room_invite_filter_all'),
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: !_duelFindFriendsOnly ? AppColors.background : Colors.white70,
                      ),
                    ),
                  ),
                  selected: !_duelFindFriendsOnly,
                  selectedColor: AppColors.cyan,
                  backgroundColor: AppColors.background,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    if (!_duelFindFriendsOnly) return;
                    setState(() => _duelFindFriendsOnly = false);
                    _saveCurrentModePrefs();
                    _searchAvailablePlayers();
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ChoiceChip(
                  label: SizedBox(
                    width: double.infinity,
                    child: Text(
                      i18n.t('room_invite_filter_friends'),
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _duelFindFriendsOnly ? AppColors.background : Colors.white70,
                      ),
                    ),
                  ),
                  selected: _duelFindFriendsOnly,
                  selectedColor: AppColors.cyan,
                  backgroundColor: AppColors.background,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    if (_duelFindFriendsOnly) return;
                    setState(() => _duelFindFriendsOnly = true);
                    _saveCurrentModePrefs();
                    _searchAvailablePlayers();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _duelFilterLeague,
                  dropdownColor: AppColors.surface,
                  decoration: InputDecoration(
                    labelText: i18n.t('room_create_league'),
                    filled: true,
                    fillColor: AppColors.background,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: [
                    DropdownMenuItem(value: 'all', child: Text(i18n.t('room_create_all_leagues'))),
                    DropdownMenuItem(value: 'BRONZE', child: Text(i18n.t('league_bronze'))),
                    DropdownMenuItem(value: 'SILVER', child: Text(i18n.t('room_create_league_silver'))),
                    DropdownMenuItem(value: 'GOLD', child: Text(i18n.t('room_create_league_gold'))),
                  ],
                  onChanged: (v) => setState(() => _duelFilterLeague = v ?? 'all'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _duelFilterGender,
                  dropdownColor: AppColors.surface,
                  decoration: InputDecoration(
                    labelText: i18n.t('room_create_gender'),
                    filled: true,
                    fillColor: AppColors.background,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: [
                    DropdownMenuItem(value: 'all', child: Text(i18n.t('room_create_all_genders'))),
                    DropdownMenuItem(value: 'M', child: Text(i18n.t('gender_m'))),
                    DropdownMenuItem(value: 'F', child: Text(i18n.t('gender_f'))),
                  ],
                  onChanged: (v) => setState(() => _duelFilterGender = v ?? 'all'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isSearchingPlayers ? null : _searchAvailablePlayers,
              icon: _isSearchingPlayers
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.search, size: 18),
              label: Text(i18n.t('room_create_find_players')),
            ),
          ),
          if (_hasSearchedPlayers) ...[
            const SizedBox(height: 8),
            if (_availablePlayers.isEmpty)
              Text(
                _duelFindFriendsOnly
                    ? i18n.t('room_invite_no_friend_found')
                    : i18n.t('room_create_no_players'),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              )
            else
              ..._availablePlayers.take(6).map((p) {
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    radius: 16,
                    backgroundColor: AppColors.surfaceLight,
                    child: Icon(Icons.person, size: 16, color: AppColors.cyan),
                  ),
                  title: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '@${p.login}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (!_duelFindFriendsOnly && p.isFriend) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFF22C55E).withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: const Color(0xFF22C55E).withValues(alpha: 0.5),
                            ),
                          ),
                          child: Text(
                            i18n.t('room_invite_friend_badge'),
                            style: const TextStyle(
                              color: Color(0xFF86EFAC),
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  subtitle: Text('${i18n.t(LeagueTier.fromString(p.league).i18nKey)} · ${p.duelPoints} pts', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  trailing: TextButton(
                    onPressed: () => setState(
                      () => _duelTargetController.text = p.login.isNotEmpty ? p.login : p.userId,
                    ),
                    child: Text(i18n.t('room_create_select')),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }

  Widget _buildMultiOptions(String lang, I18nNotifier i18n) {
    final df = DateFormat('dd/MM/yyyy HH:mm');
    final maxP = widget.quota.maxParticipants.clamp(2, 100);
    final maxBots = widget.quota.maxBots.clamp(0, 20);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                i18n.t('room_create_max_participants'),
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
              ),
              Text(
                '$_maxParticipants / $maxP',
                style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w900),
              ),
            ],
          ),
          Slider(
            value: _maxParticipants.clamp(2, maxP).toDouble(),
            min: 2,
            max: maxP.toDouble(),
            divisions: (maxP - 2).clamp(1, 98),
            activeColor: AppColors.cyan,
            onChanged: (v) => setState(() => _maxParticipants = v.round()),
          ),
          const SizedBox(height: 8),
          Text(
            i18n.t('room_create_start_mode'),
            style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: Text(i18n.t('room_create_manual_host')),
                  selected: _startMode == 'manual',
                  selectedColor: AppColors.cyan,
                  labelStyle: TextStyle(
                    color: _startMode == 'manual' ? AppColors.background : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) => setState(() => _startMode = 'manual'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: Text(i18n.t('room_create_scheduled')),
                  selected: _startMode == 'scheduled',
                  selectedColor: AppColors.cyan,
                  labelStyle: TextStyle(
                    color: _startMode == 'scheduled' ? AppColors.background : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) => setState(() => _startMode = 'scheduled'),
                ),
              ),
            ],
          ),
          if (_startMode == 'scheduled') ...[
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule, color: AppColors.cyan),
              title: Text(df.format(_scheduledDateTime), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              trailing: TextButton(
                onPressed: () async {
                  final picked = await _pickDateTime(_scheduledDateTime);
                  if (picked != null) setState(() => _scheduledDateTime = picked);
                },
                child: Text(i18n.t('room_create_edit')),
              ),
            ),
            DropdownButtonFormField<String>(
              value: _selectedTimezone,
              dropdownColor: AppColors.surface,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: i18n.t('room_create_timezone'),
                filled: true,
                fillColor: AppColors.background,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              items: kSupportedTimezones
                  .map((tz) => DropdownMenuItem(value: tz.id, child: Text(i18n.t(tz.i18nKey), overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (v) => setState(() => _selectedTimezone = v ?? 'Europe/Paris'),
            ),
          ],
          if (maxBots > 0) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  i18n.t('room_create_additional_bots'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                ),
                Text(
                  '$_multiBotCount / $maxBots',
                  style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w900),
                ),
              ],
            ),
            Slider(
              value: _multiBotCount.clamp(0, maxBots).toDouble(),
              min: 0,
              max: maxBots.toDouble(),
              divisions: maxBots.clamp(1, 20),
              activeColor: AppColors.cyan,
              onChanged: (v) => setState(() => _multiBotCount = v.round()),
            ),
            if (_multiBotCount > 0) ...[
              Text(
                i18n.t('room_create_bots_pace_range', {
                  'min': formatPaceSeconds(_botMinPace),
                  'max': formatPaceSeconds(_botMaxPace),
                }),
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ],
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              i18n.t('room_create_manual_approval'),
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            value: _requireApproval,
            activeColor: AppColors.cyan,
            onChanged: (v) => setState(() => _requireApproval = v),
          ),
          const SizedBox(height: 10),
          Text(
            i18n.t('room_create_invite_title'),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            i18n.t('room_create_invite_hint'),
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const SizedBox(height: 8),
          InviteeAutocompleteField(
            invitees: _multiInvitees,
            onChanged: (list) => setState(() => _multiInvitees = list),
            maxInvitees: (maxP - (widget.quota.isUserAdmin ? 0 : 1)).clamp(1, 100),
            enabled: !_isSubmitting,
            initialFriendsOnly: _multiFriendsOnly,
            onFriendsOnlyChanged: (val) {
              _multiFriendsOnly = val;
              _saveCurrentModePrefs();
            },
          ),
          if (widget.quota.canUpgrade && widget.quota.hasSubscriberRights) ...[
            const SizedBox(height: 6),
            Text(
              i18n.t('room_create_multi_upgrade_note', {
                'tier': widget.quota.localizedTierName((k) => i18n.t(k)),
                'maxP': maxP,
                'maxBots': maxBots,
              }),
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 6),
            _buildUpgradeButton(lang, i18n, label: i18n.t('room_create_upgrade_club_elite')),
          ],
        ],
      ),
    );
  }

  Widget _buildScenerySelector(I18nNotifier i18n) {
    final canSelect = _canSelectScenery;
    final effectiveScenery = canSelect ? _selectedScenery : Regatta3DScenery.nature;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141A28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: canSelect ? AppColors.cyan.withOpacity(0.35) : Colors.white12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                canSelect ? Icons.landscape_rounded : Icons.lock_outline_rounded,
                size: 16,
                color: canSelect ? AppColors.cyan : Colors.amberAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  i18n.t('room_create_scenery_title'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (!canSelect)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
                    ),
                    child: Text(
                      i18n.t('room_create_scenery_badge'),
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            canSelect
                ? i18n.t('room_create_scenery_desc')
                : i18n.t('room_create_scenery_locked_desc'),
            style: const TextStyle(color: Colors.white60, fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          if (canSelect)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final scenery in Regatta3DScenery.values)
                  ChoiceChip(
                    selected: effectiveScenery == scenery,
                    label: Text(_sceneryLabel(scenery, i18n)),
                    labelStyle: TextStyle(
                      color: effectiveScenery == scenery
                          ? const Color(0xFF060D1D)
                          : Colors.white70,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                    selectedColor: AppColors.cyan,
                    backgroundColor: const Color(0xFF1E2638),
                    onSelected: (_) => setState(() => _selectedScenery = scenery),
                  ),
              ],
            )
          else
            Chip(
              avatar: const Icon(Icons.lock_rounded, size: 14, color: Colors.white54),
              label: Text(
                _sceneryLabel(Regatta3DScenery.nature, i18n),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              backgroundColor: const Color(0xFF1E2638),
              side: const BorderSide(color: Colors.white12),
            ),
        ],
      ),
    );
  }

  String _sceneryLabel(Regatta3DScenery scenery, I18nNotifier i18n) {
    switch (scenery) {
      case Regatta3DScenery.nature:
        return i18n.t('race_settings_scenery_nature');
      case Regatta3DScenery.paris:
        return i18n.t('race_settings_scenery_paris');
      case Regatta3DScenery.newYork:
        return i18n.t('race_settings_scenery_new_york');
      case Regatta3DScenery.venice:
        return i18n.t('race_settings_scenery_venice');
      case Regatta3DScenery.cairo:
        return i18n.t('race_settings_scenery_cairo');
      case Regatta3DScenery.london:
        return i18n.t('race_settings_scenery_london');
      case Regatta3DScenery.istanbul:
        return i18n.t('race_settings_scenery_istanbul');
      case Regatta3DScenery.budapest:
        return i18n.t('race_settings_scenery_budapest');
      case Regatta3DScenery.phnomPenh:
        return i18n.t('race_settings_scenery_phnom_penh');
      case Regatta3DScenery.delft:
        return i18n.t('race_settings_scenery_delft');
    }
  }
}
