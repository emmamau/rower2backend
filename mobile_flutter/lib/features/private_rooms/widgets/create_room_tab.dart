import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/web_launcher.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/user_profile.dart';
import '../models/private_room_models.dart';
import '../models/coach_models.dart';
import 'coach_plan_editor_dialog.dart';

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

  // Duel 1v1
  final _duelTargetController = TextEditingController();
  DateTime _duelSlotStart = DateTime.now().add(const Duration(hours: 2));
  int _duelDurationMinutes = 60;
  String _duelFilterLeague = 'all';
  String _duelFilterGender = 'all';
  bool _isSearchingPlayers = false;
  List<AvailableDuelPlayerModel> _availablePlayers = [];
  bool _hasSearchedPlayers = false;

  bool _isSubmitting = false;
  String? _errorMessage;
  bool _errorSuggestsUpgrade = false;

  @override
  void initState() {
    super.initState();
    _maxParticipants = _maxParticipants.clamp(2, widget.quota.maxParticipants.clamp(2, 100));
    _multiBotCount = _multiBotCount.clamp(0, widget.quota.maxBots.clamp(0, 20));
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

  String _extractError(Object e, bool isFr) {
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
        ? (isFr ? 'Erreur lors de la création.' : 'Creation error.')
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
          _errorMessage = _extractError(e, ref.read(i18nProvider) == 'fr');
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final isFr = ref.read(i18nProvider) == 'fr';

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
      _rejectWithOffer(isFr
          ? 'Plafond atteint pour votre offre (${widget.quota.tierName}) : ${widget.quota.concurrent.max} salon(s) simultané(s) max. Fermez un salon existant ou passez à une offre supérieure.'
          : 'Limit reached for your plan (${widget.quota.tierName}): max ${widget.quota.concurrent.max} concurrent room(s). Close an existing room or upgrade your plan.');
      return;
    }
    if (widget.quota.isWeeklyReached) {
      _rejectWithOffer(isFr
          ? 'Quota hebdomadaire atteint pour votre offre (${widget.quota.tierName}) : ${widget.quota.weekly.max} salons/semaine. Passez à une offre supérieure pour en créer davantage.'
          : 'Weekly quota reached for your plan (${widget.quota.tierName}): ${widget.quota.weekly.max} rooms/week. Upgrade your plan for more.');
      return;
    }

    // 2. Contrôle strict de la distance selon l'offre sur TOUS les modes (sans troncature silencieuse)
    if (_targetDistance < 100) {
      _rejectWithOffer(
        isFr ? 'La distance minimale est de 100m.' : 'Minimum distance is 100m.',
        suggestUpgrade: false,
      );
      return;
    }
    if (!widget.quota.isUserAdmin && _targetDistance > widget.quota.maxDistance) {
      _rejectWithOffer(isFr
          ? 'Distance de ${_targetDistance}m non autorisée avec votre offre (${widget.quota.tierName} : max ${widget.quota.maxDistance}m). Souscrivez une offre supérieure pour débloquer plus de distance.'
          : 'Distance of ${_targetDistance}m is not allowed on your plan (${widget.quota.tierName}: max ${widget.quota.maxDistance}m). Upgrade your plan to unlock longer distances.');
      return;
    }

    // Duel 1v1 flow
    if (_gameMode == PrivateGameMode.duel1v1) {
      if (!widget.quota.isUserAdmin && !widget.quota.canCreateDuel1v1) {
        _rejectWithOffer(isFr
            ? 'Votre offre (${widget.quota.tierName}) ne vous autorise pas à créer des duels 1v1.'
            : 'Your plan (${widget.quota.tierName}) does not allow creating 1v1 duels.');
        return;
      }
      final rawTarget = _duelTargetController.text.trim();
      final target = rawTarget.contains('@') && rawTarget.contains('.')
          ? rawTarget
          : rawTarget.replaceFirst(RegExp(r'^@+'), '').trim();
      if (target.isEmpty) {
        _rejectWithOffer(
          isFr
              ? 'Saisissez le pseudo ou l\'e-mail de votre adversaire.'
              : 'Enter your opponent username or email.',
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
          if (_titleController.text.trim().isNotEmpty) 'title': _titleController.text.trim(),
        });
        if (!mounted) return;
        setState(() => _isSubmitting = false);
        final msg = (res.data is Map ? res.data['message'] : null)?.toString() ??
            (isFr ? 'Défi Duel 1v1 envoyé !' : '1v1 Duel challenge sent!');
        widget.onDuelCreated(msg);
      } catch (e) {
        if (mounted) {
          setState(() {
            _isSubmitting = false;
            _errorMessage = _extractError(e, isFr);
            _errorSuggestsUpgrade = _isQuotaOrOfferException(e) && widget.quota.canUpgrade;
          });
        }
      }
      return;
    }

    // 3. Contrôles Multi-joueurs (accès abonné + participants + bots)
    if (_gameMode == PrivateGameMode.multi) {
      if (!widget.quota.hasSubscriberRights) {
        _rejectWithOffer(isFr
            ? 'La création de salon multi-joueurs est réservée aux offres Compétiteur et Club / Élite.'
            : 'Multi-player room creation is reserved for Competitor and Club / Elite plans.');
        return;
      }
      if (!widget.quota.isUserAdmin && _maxParticipants > widget.quota.maxParticipants) {
        _rejectWithOffer(isFr
            ? 'Votre offre (${widget.quota.tierName}) autorise au maximum ${widget.quota.maxParticipants} participants par salon.'
            : 'Your plan (${widget.quota.tierName}) allows up to ${widget.quota.maxParticipants} participants per room.');
        return;
      }
      if (!widget.quota.isUserAdmin && _multiBotCount > widget.quota.maxBots) {
        _rejectWithOffer(isFr
            ? 'Votre offre (${widget.quota.tierName}) autorise au maximum ${widget.quota.maxBots} bot(s) par salon.'
            : 'Your plan (${widget.quota.tierName}) allows up to ${widget.quota.maxBots} bot(s) per room.');
        return;
      }
    }

    final rawTitle = _titleController.text.trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (_gameMode == PrivateGameMode.solo
            ? 'Solo ${_targetDistance}m'
            : _gameMode == PrivateGameMode.botDuel
                ? 'Duel Bot ${_targetDistance}m'
                : 'Régate ${_targetDistance}m');

    if (_gameMode == PrivateGameMode.botDuel && !_coachModeEnabled && _isCustomBotPace && _botPaceError != null) {
      _rejectWithOffer(_botPaceError!, suggestUpgrade: false);
      return;
    }
    if (_gameMode == PrivateGameMode.botDuel && _coachModeEnabled) {
      if (!_isClubEliteOrAdmin) {
        _rejectWithOffer(
          isFr ? 'Le Mode Coach est réservé aux abonnés Club / Élite.' : 'Coach Mode is reserved for Club / Élite subscribers.',
          suggestUpgrade: true,
        );
        return;
      }
      if (_coachModeType == 'ghost' && (_ghostPr == null || !_ghostPr!.found)) {
        _rejectWithOffer(
          isFr ? 'Aucun record personnel terminé trouvé sur ${_targetDistance}m.' : 'No finished personal record found for ${_targetDistance}m.',
          suggestUpgrade: false,
        );
        return;
      }
      if (_coachModeType == 'plan' && (_selectedCoachPlanId == null || _selectedCoachPlanId!.isEmpty)) {
        _rejectWithOffer(
          isFr ? 'Veuillez sélectionner ou créer un plan d\'entraînement.' : 'Please select or create a training plan.',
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
        if (isSolo || isBotDuel)
          'botStartMode': isSolo ? _soloStartMode : 'first_stroke',
        'isBotDuel': isBotDuel,
        if (isBotDuel && _coachModeEnabled) 'coachMode': _coachModeType,
        if (isBotDuel && _coachModeEnabled && _coachModeType == 'plan' && _selectedCoachPlanId != null)
          'coachPlanId': _selectedCoachPlanId,
        'isDuel1v1': false,
        'isSolo': isSolo,
        'gameMode': _gameMode.apiValue,
        'mode': _gameMode.apiValue,
      };

      final res = await ref.read(apiClientProvider).createPrivateRace(payload);
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      if (res.data is Map) {
        final created = PrivateRoomSummary.fromJson(
          Map<String, dynamic>.from(res.data as Map),
        );
        widget.onRoomCreated(created);
      } else {
        throw Exception(isFr ? 'Réponse serveur invalide.' : 'Invalid server response.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = _extractError(e, isFr);
          _errorSuggestsUpgrade = _isQuotaOrOfferException(e) && widget.quota.canUpgrade;
        });
      }
    }
  }

  Widget _buildUpgradeButton(String lang, bool isFr, {String? label}) {
    return OutlinedButton.icon(
      onPressed: () => openWebPlatform(context, lang: lang),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.amberAccent,
        side: const BorderSide(color: Colors.amberAccent),
      ),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(label ?? (isFr ? 'Voir les offres sur le Web' : 'View plans on Web')),
    );
  }

  Widget _buildQuotaLimitAlert(String lang, bool isFr) {
    final isConc = widget.quota.isConcurrentReached;
    final msg = isConc
        ? (isFr
            ? 'Plafond de salons simultanés atteint (${widget.quota.concurrent.current}/${widget.quota.concurrent.max} pour l\'offre ${widget.quota.tierName}). Fermez un salon existant ou souscrivez une offre supérieure.'
            : 'Concurrent room limit reached (${widget.quota.concurrent.current}/${widget.quota.concurrent.max} for ${widget.quota.tierName}). Close an existing room or upgrade your plan.')
        : (isFr
            ? 'Quota hebdomadaire atteint (${widget.quota.weekly.current}/${widget.quota.weekly.max} cette semaine pour l\'offre ${widget.quota.tierName}). Souscrivez une offre supérieure pour créer plus de salons.'
            : 'Weekly room quota reached (${widget.quota.weekly.current}/${widget.quota.weekly.max} this week for ${widget.quota.tierName}). Upgrade your plan to create more rooms.');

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
                  isFr ? 'Quota de salons atteint' : 'Room quota reached',
                  style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(msg, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          if (widget.quota.canUpgrade) ...[
            const SizedBox(height: 8),
            _buildUpgradeButton(lang, isFr, label: isFr ? 'Souscrire une offre supérieure' : 'Upgrade plan on Web'),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(i18nProvider);
    final isFr = lang == 'fr';
    final isQuotaBlocked = widget.quota.isConcurrentReached || widget.quota.isWeeklyReached;

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildQuotaBanner(isFr),
                  if (isQuotaBlocked) ...[
                    const SizedBox(height: 10),
                    _buildQuotaLimitAlert(lang, isFr),
                  ],
                  const SizedBox(height: 12),

                  Text(
                    isFr ? '1. MODE DE JEU' : '1. GAME MODE',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildModeSelector(isFr),
                  const SizedBox(height: 12),

                  if (_gameMode == PrivateGameMode.multi && !widget.quota.hasSubscriberRights) ...[
                    _buildSubscriptionGateCard(lang, isFr),
                    const SizedBox(height: 12),
                  ],

                  Text(
                    isFr ? '2. PARAMÈTRES DE LA COURSE' : '2. RACE SETTINGS',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildCommonFields(lang, isFr),
                  const SizedBox(height: 12),

                  if (_gameMode == PrivateGameMode.solo) _buildSoloOptions(isFr),
                  if (_gameMode == PrivateGameMode.botDuel) _buildBotDuelOptions(isFr),
                  if (_gameMode == PrivateGameMode.duel1v1) _buildDuel1v1Options(isFr),
                  if (_gameMode == PrivateGameMode.multi) _buildMultiOptions(lang, isFr),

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
                              isFr,
                              label: isFr ? 'Souscrire une offre supérieure' : 'Upgrade plan on Web',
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
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: const BoxDecoration(
              color: Color(0xFF0F141E),
              border: Border(top: BorderSide(color: Colors.white10)),
            ),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _isSubmitting ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.cyan,
                  foregroundColor: AppColors.background,
                  padding: const EdgeInsets.symmetric(vertical: 14),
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
                      ? (isFr ? 'CRÉATION EN COURS...' : 'CREATING...')
                      : _gameMode == PrivateGameMode.duel1v1
                          ? (isFr ? 'ENVOYER LE DÉFI DUEL 1V1' : 'SEND 1V1 DUEL CHALLENGE')
                          : (isFr ? 'CRÉER LE SALON PRIVÉ' : 'CREATE PRIVATE ROOM'),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuotaBanner(bool isFr) {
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
                        q.isUserAdmin ? 'ADMIN' : q.tierName.toUpperCase(),
                        style: const TextStyle(
                          color: AppColors.cyan,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isFr ? 'Max ${q.maxDistance}m' : 'Max ${q.maxDistance}m',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  isFr
                      ? 'Actifs : ${q.concurrent.current}/${q.concurrent.max} · Hebdo : ${q.weekly.current}/${q.weekly.max}'
                      : 'Active: ${q.concurrent.current}/${q.concurrent.max} · Weekly: ${q.weekly.current}/${q.weekly.max}',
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

  Widget _buildModeSelector(bool isFr) {
    final modes = [
      (
        mode: PrivateGameMode.solo,
        icon: Icons.person,
        label: isFr ? 'Solo' : 'Solo',
        sub: isFr ? '1er coup / chrono' : '1st stroke / timer',
        locked: false,
      ),
      (
        mode: PrivateGameMode.botDuel,
        icon: Icons.smart_toy,
        label: isFr ? 'Duel Bot' : 'Bot Duel',
        sub: isFr ? 'Allure réglable' : 'Custom pace',
        locked: false,
      ),
      (
        mode: PrivateGameMode.duel1v1,
        icon: Icons.sports_mma,
        label: 'Duel 1v1',
        sub: isFr ? 'Défier un rameur' : 'Challenge a rower',
        locked: !widget.quota.isUserAdmin && !widget.quota.canCreateDuel1v1,
      ),
      (
        mode: PrivateGameMode.multi,
        icon: Icons.groups,
        label: isFr ? 'Multi-joueurs' : 'Multi-player',
        sub: isFr ? 'Jusqu\'à ${widget.quota.maxParticipants} pers.' : 'Up to ${widget.quota.maxParticipants} racers',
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
        if (_gameMode == PrivateGameMode.multi) {
          _maxParticipants = _maxParticipants.clamp(2, widget.quota.maxParticipants);
        }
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

  Widget _buildSubscriptionGateCard(String lang, bool isFr) {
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
            isFr
                ? '🔒 Mode Multi-joueurs réservé aux offres Compétiteur et Club / Élite'
                : '🔒 Multi-player mode is reserved for Competitor and Club / Elite plans',
            style: const TextStyle(
              color: Colors.amberAccent,
              fontWeight: FontWeight.w800,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFr
                ? 'Votre offre actuelle (${widget.quota.tierName}) permet 1 invité via Duel 1v1. Souscrivez une offre Compétiteur (5 joueurs, 3 bots, 5000m) ou Club / Élite (10 joueurs, 5 bots, 10000m) sur la plateforme web.'
                : 'Your current plan (${widget.quota.tierName}) allows 1 guest via 1v1 Duel. Subscribe to Competitor (5 players, 3 bots, 5000m) or Club / Elite (10 players, 5 bots, 10000m) on the web platform.',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 8),
          _buildUpgradeButton(lang, isFr),
        ],
      ),
    );
  }

  Widget _buildCommonFields(String lang, bool isFr) {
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
              labelText: isFr ? 'Nom du salon (optionnel)' : 'Room title (optional)',
              hintText: isFr ? 'Ex: Entrainement 2000m' : 'e.g. 2000m Training',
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
              isFr ? 'Distance cible (mètres)' : 'Target distance (meters)',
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
                labelText: isFr
                    ? 'Distance personnalisée (100 - ${widget.quota.maxDistance}m)'
                    : 'Custom distance (100 - ${widget.quota.maxDistance}m)',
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
                    isFr
                        ? 'Distance max pour l\'offre ${widget.quota.tierName} : ${widget.quota.maxDistance}m.'
                        : 'Max distance for ${widget.quota.tierName} plan: ${widget.quota.maxDistance}m.',
                    style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  if (widget.quota.canUpgrade) ...[
                    const SizedBox(height: 6),
                    _buildUpgradeButton(lang, isFr, label: isFr ? 'Débloquer plus de distance' : 'Unlock longer distances'),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSoloOptions(bool isFr) {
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
            isFr ? 'Déclenchement du départ' : 'Start trigger',
            style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: Text(isFr ? '1er coup de rame' : '1st stroke'),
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
                  label: Text(isFr ? 'Compte à rebours' : 'Countdown'),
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

  Future<void> _openPlanEditor(bool isFr, {CoachPlan? existing}) async {
    final saved = await showDialog<CoachPlan>(
      context: context,
      builder: (_) => CoachPlanEditorDialog(initialPlan: existing, isFr: isFr),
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

  Widget _buildBotDuelOptions(bool isFr) {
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
                    isFr ? 'Mode Coach' : 'Coach Mode',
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
                    child: const Text(
                      'Club / Élite',
                      style: TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.w800),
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
                  isFr
                      ? 'Affrontez votre meilleur fantôme (PR) ou suivez jusqu\'à 10 plans d\'entraînement guidés en direct.'
                      : 'Race your personal best ghost (PR) or follow up to 10 structured coaching plans live.',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 8),
                _buildUpgradeButton(
                  lang,
                  isFr,
                  label: isFr ? 'Débloquer avec Club / Élite' : 'Unlock with Club / Élite',
                ),
              ] else if (_coachModeEnabled) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(isFr ? '👻 Mon Fantôme (PR)' : '👻 My Ghost (PR)'),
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
                      label: Text(isFr ? '📋 Plan d\'entraînement' : '📋 Training Plan'),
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
                        isFr
                            ? '🏆 PR sur ${_targetDistance}m : ${formatPaceSeconds(_ghostPr!.bestPaceSec!)}/500m'
                            : '🏆 PR on ${_targetDistance}m: ${formatPaceSeconds(_ghostPr!.bestPaceSec!)}/500m',
                        style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    )
                  else
                    Text(
                      isFr
                          ? 'Aucun record personnel terminé trouvé sur ${_targetDistance}m.'
                          : 'No finished personal record found for ${_targetDistance}m.',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                ] else ...[
                  Text(
                    isFr
                        ? 'Distance libre : fin automatique à la fin du plan (0 pt de ligue, stats enregistrées).'
                        : 'Free distance: auto-finishes at end of plan (0 league pts, stats saved).',
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${isFr ? 'Mes plans' : 'My plans'} (${_coachPlans.length}/10)',
                        style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      TextButton.icon(
                        onPressed: _coachPlans.length >= 10 ? null : () => _openPlanEditor(isFr),
                        icon: const Icon(Icons.add, size: 16, color: AppColors.cyan),
                        label: Text(isFr ? 'Nouveau plan' : 'New plan', style: const TextStyle(color: AppColors.cyan)),
                      ),
                    ],
                  ),
                  if (_loadingCoachPlans)
                    const LinearProgressIndicator(color: AppColors.cyan)
                  else if (_coachPlans.isEmpty)
                    Text(
                      isFr ? 'Aucun plan enregistré.' : 'No saved plans yet.',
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
                                      '~${_formatDurationShort(p.estimatedDurationSec)} · ~${p.estimatedDistanceM}m · ${p.blocks.length} bloc(s)',
                                      style: const TextStyle(color: Colors.white60, fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.white70),
                                onPressed: () => _openPlanEditor(isFr, existing: p),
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
                  isFr ? 'Allure du Bot (/500m)' : 'Bot Pace (/500m)',
                  style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...kBotPacePresets.map((p) {
                      final selected = !_isCustomBotPace && _botMaxPace == p.paceSeconds;
                      return ChoiceChip(
                        label: Text('${isFr ? p.labelFr : p.labelEn} (${p.timeLabel})'),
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
                      label: Text(isFr ? 'Personnalisée' : 'Custom'),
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
                      labelText: isFr ? 'Allure m:ss (1:45 à 2:45)' : 'Pace m:ss (1:45 to 2:45)',
                      errorText: _botPaceError,
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (v) {
                      final p = parsePaceText(v);
                      setState(() {
                        if (p == null || p < kBotPaceMinSeconds || p > kBotPaceMaxSeconds) {
                          _botPaceError = isFr
                              ? 'Allure entre 1:45 et 2:45 /500m.'
                              : 'Pace between 1:45 and 2:45 /500m.';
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

  Widget _buildDuel1v1Options(bool isFr) {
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
              labelText: isFr ? 'Adversaire (@pseudo ou e-mail)' : 'Opponent (@username or email)',
              hintText: isFr ? 'Ex: @marc_rower ou ami@mail.com' : 'e.g. @marc_rower or friend@mail.com',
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
              isFr ? 'Créneau du duel' : 'Duel time slot',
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
              child: Text(isFr ? 'MODIFIER' : 'EDIT'),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFr ? 'Durée du créneau' : 'Slot duration',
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
            isFr ? 'Rechercher un adversaire disponible' : 'Find an available opponent',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _duelFilterLeague,
                  dropdownColor: AppColors.surface,
                  decoration: InputDecoration(
                    labelText: isFr ? 'Ligue' : 'League',
                    filled: true,
                    fillColor: AppColors.background,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('Toutes')),
                    DropdownMenuItem(value: 'BRONZE', child: Text('Bronze')),
                    DropdownMenuItem(value: 'SILVER', child: Text('Argent')),
                    DropdownMenuItem(value: 'GOLD', child: Text('Or')),
                    DropdownMenuItem(value: 'DIAMOND', child: Text('Diamant')),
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
                    labelText: isFr ? 'Genre' : 'Gender',
                    filled: true,
                    fillColor: AppColors.background,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('Tous')),
                    DropdownMenuItem(value: 'M', child: Text('H / M')),
                    DropdownMenuItem(value: 'F', child: Text('F')),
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
              label: Text(isFr ? 'Chercher des joueurs dispos' : 'Find available players'),
            ),
          ),
          if (_hasSearchedPlayers) ...[
            const SizedBox(height: 8),
            if (_availablePlayers.isEmpty)
              Text(
                isFr ? 'Aucun joueur disponible sur ce créneau.' : 'No players available for this slot.',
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
                  title: Text('@${p.login}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  subtitle: Text('${p.league} · ${p.duelPoints} pts', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  trailing: TextButton(
                    onPressed: () => setState(
                      () => _duelTargetController.text = p.login.isNotEmpty ? p.login : p.userId,
                    ),
                    child: Text(isFr ? 'CHOISIR' : 'SELECT'),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }

  Widget _buildMultiOptions(String lang, bool isFr) {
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
                isFr ? 'Participants max' : 'Max participants',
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
            isFr ? 'Mode de départ' : 'Start mode',
            style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: Text(isFr ? 'Manuel (hôte)' : 'Manual (host)'),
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
                  label: Text(isFr ? 'Programmé' : 'Scheduled'),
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
                child: Text(isFr ? 'MODIFIER' : 'EDIT'),
              ),
            ),
            DropdownButtonFormField<String>(
              value: _selectedTimezone,
              dropdownColor: AppColors.surface,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: isFr ? 'Fuseau horaire' : 'Timezone',
                filled: true,
                fillColor: AppColors.background,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              items: kSupportedTimezones
                  .map((tz) => DropdownMenuItem(value: tz.id, child: Text(tz.label, overflow: TextOverflow.ellipsis)))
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
                  isFr ? 'Bots complémentaires' : 'Additional bots',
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
                isFr
                    ? 'Allure bots : ${formatPaceSeconds(_botMinPace)} - ${formatPaceSeconds(_botMaxPace)} /500m'
                    : 'Bots pace: ${formatPaceSeconds(_botMinPace)} - ${formatPaceSeconds(_botMaxPace)} /500m',
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ],
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              isFr ? 'Approbation manuelle des participants' : 'Manual participant approval',
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            value: _requireApproval,
            activeColor: AppColors.cyan,
            onChanged: (v) => setState(() => _requireApproval = v),
          ),
          if (widget.quota.canUpgrade && widget.quota.hasSubscriberRights) ...[
            const SizedBox(height: 6),
            Text(
              isFr
                  ? 'Offre ${widget.quota.tierName} : max $maxP joueurs et $maxBots bots. Passez à Club / Élite pour jusqu\'à 10 joueurs et 5 bots.'
                  : '${widget.quota.tierName} plan: max $maxP players and $maxBots bots. Upgrade to Club / Elite for up to 10 players and 5 bots.',
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 6),
            _buildUpgradeButton(lang, isFr, label: isFr ? 'Passer à Club / Élite' : 'Upgrade to Club / Elite'),
          ],
        ],
      ),
    );
  }
}
