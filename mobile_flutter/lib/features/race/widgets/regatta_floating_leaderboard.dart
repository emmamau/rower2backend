import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../controllers/race_controller.dart';
import '../models/live_racer_metric.dart';
import '../models/regatta_preferences.dart';

/// Formate une durée finale en `mm:ss` (ou `hh:mm:ss` si >= 1 h).
/// Retourne `--:--` si la valeur est absente, nulle ou négative.
String formatLeaderboardDuration(int? seconds) {
  if (seconds == null || seconds <= 0) return '--:--';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final sStr = s.toString().padLeft(2, '0');
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:$sStr';
  }
  return '${m.toString().padLeft(2, '0')}:$sStr';
}

/// Formate l'écart temps par rapport au leader (`+Xs` ou `+m:ss` si >= 60 s).
String formatLeaderboardTimeGap(int diffSeconds) {
  final safe = diffSeconds < 0 ? 0 : diffSeconds;
  if (safe < 60) return '+${safe}s';
  final m = safe ~/ 60;
  final s = safe % 60;
  return '+$m:${s.toString().padLeft(2, '0')}';
}

/// Retourne la valeur principale affichée dans le classement instantané de la ligne d'eau :
/// - `DNF` si abandonné
/// - Temps final effectif (`mm:ss` / `hh:mm:ss`, sinon `--:--`) si arrivé
/// - Distance parcourue (`1245m`) si encore en course
String formatLeaderboardPrimaryValue(LiveRacerMetric racer) {
  if (racer.isAbandoned) return 'DNF';
  if (racer.isFinished) return formatLeaderboardDuration(racer.finishTimeSeconds);
  return '${racer.dist}m';
}

/// Retourne l'écart affiché dans la colonne de droite du classement instantané.
String formatLeaderboardGapValue({
  required LiveRacerMetric racer,
  required LiveRacerMetric leader,
  required int index,
  required String firstLabel,
}) {
  if (racer.isAbandoned) return '';
  if (index == 0) {
    if (!racer.isFinished && racer.dist <= 0) return '--';
    return firstLabel;
  }
  if (racer.isFinished) {
    final leaderTime = leader.finishTimeSeconds;
    final racerTime = racer.finishTimeSeconds;
    if (leader.isFinished &&
        leaderTime != null &&
        leaderTime > 0 &&
        racerTime != null &&
        racerTime > 0) {
      return formatLeaderboardTimeGap(racerTime - leaderTime);
    }
    return '--';
  }
  final gap = (leader.dist - racer.dist).clamp(0, 1 << 30);
  return '-${gap}m';
}

/// Convertit un code pays ISO-2 (ex: `fr`, `de`, `US`) ou un nom de pays en drapeau emoji.
String? countryToFlagEmoji(String? country) {
  if (country == null) return null;
  final raw = country.trim();
  if (raw.isEmpty) return null;
  final lower = raw.toLowerCase();

  const nameToIso = <String, String>{
    'france': 'FR',
    'allemagne': 'DE',
    'germany': 'DE',
    'deutschland': 'DE',
    'suisse': 'CH',
    'switzerland': 'CH',
    'schweiz': 'CH',
    'belgique': 'BE',
    'belgium': 'BE',
    'belgie': 'BE',
    'belgië': 'BE',
    'canada': 'CA',
    'royaume-uni': 'GB',
    'royaume uni': 'GB',
    'united kingdom': 'GB',
    'uk': 'GB',
    'great britain': 'GB',
    'angleterre': 'GB',
    'england': 'GB',
    'états-unis': 'US',
    'etats-unis': 'US',
    'united states': 'US',
    'usa': 'US',
    'espagne': 'ES',
    'spain': 'ES',
    'españa': 'ES',
    'italie': 'IT',
    'italy': 'IT',
    'italia': 'IT',
    'pays-bas': 'NL',
    'pays bas': 'NL',
    'netherlands': 'NL',
    'nederland': 'NL',
    'portugal': 'PT',
    'australie': 'AU',
    'australia': 'AU',
    'nouvelle-zélande': 'NZ',
    'nouvelle-zelande': 'NZ',
    'new zealand': 'NZ',
    'irlande': 'IE',
    'ireland': 'IE',
    'maroc': 'MA',
    'morocco': 'MA',
    'tunisie': 'TN',
    'tunisia': 'TN',
    'algérie': 'DZ',
    'algerie': 'DZ',
    'algeria': 'DZ',
    'japon': 'JP',
    'japan': 'JP',
    'brésil': 'BR',
    'bresil': 'BR',
    'brazil': 'BR',
    'brasil': 'BR',
    'suède': 'SE',
    'suede': 'SE',
    'sweden': 'SE',
    'norvège': 'NO',
    'norvege': 'NO',
    'norway': 'NO',
    'danemark': 'DK',
    'denmark': 'DK',
    'finlande': 'FI',
    'finland': 'FI',
    'pologne': 'PL',
    'poland': 'PL',
    'autriche': 'AT',
    'austria': 'AT',
    'österreich': 'AT',
    'république tchèque': 'CZ',
    'czechia': 'CZ',
    'czech republic': 'CZ',
    'grèce': 'GR',
    'grece': 'GR',
    'greece': 'GR',
    'turquie': 'TR',
    'turkey': 'TR',
    'türkiye': 'TR',
    'hongrie': 'HU',
    'hungary': 'HU',
    'luxembourg': 'LU',
    'mexique': 'MX',
    'mexico': 'MX',
    'argentine': 'AR',
    'argentina': 'AR',
    'chine': 'CN',
    'china': 'CN',
    'corée du sud': 'KR',
    'south korea': 'KR',
  };

  String? iso = nameToIso[lower];
  if (iso == null && raw.length == 2) {
    final upper = raw.toUpperCase();
    final c0 = upper.codeUnitAt(0);
    final c1 = upper.codeUnitAt(1);
    if (c0 >= 65 && c0 <= 90 && c1 >= 65 && c1 <= 90) {
      iso = upper;
    }
  }
  if (iso == null || iso.length != 2) return null;
  final first = 0x1F1E6 + (iso.codeUnitAt(0) - 65);
  final second = 0x1F1E6 + (iso.codeUnitAt(1) - 65);
  return String.fromCharCodes([first, second]);
}

enum RacerGenderKind { male, female, other }

/// Normalise le sexe/genre d'un joueur en type canonique pour l'icône.
RacerGenderKind? normalizeRacerGender(String? gender) {
  if (gender == null) return null;
  final g = gender.trim().toLowerCase();
  if (g.isEmpty) return null;
  if (g == 'm' || g == 'h' || g == 'male' || g == 'homme' || g == 'man' || g == 'masculin') {
    return RacerGenderKind.male;
  }
  if (g == 'f' || g == 'w' || g == 'female' || g == 'femme' || g == 'woman' || g == 'féminin' || g == 'feminin') {
    return RacerGenderKind.female;
  }
  if (g == 'autre' || g == 'other' || g == 'divers' || g == 'x' || g == 'nb') {
    return RacerGenderKind.other;
  }
  return null;
}

/// Retourne la catégorie d'âge officielle RowerRace (U19, Senior, Master A/B/C/D+).
String? resolveRacerAgeCategory({
  String? ageCategory,
  int? birthYear,
  int? referenceYear,
}) {
  final explicit = ageCategory?.trim();
  if (explicit != null && explicit.isNotEmpty) {
    return explicit;
  }
  if (birthYear == null || birthYear < 1900) return null;
  final year = referenceYear ?? DateTime.now().year;
  if (birthYear > year) return null;
  final age = year - birthYear;
  if (age < 19) return 'U19';
  if (age <= 29) return 'Senior';
  if (age <= 39) return 'Master A';
  if (age <= 49) return 'Master B';
  if (age <= 59) return 'Master C';
  return 'Master D+';
}

class RegattaFloatingLeaderboard extends ConsumerStatefulWidget {
  final List<LiveRacerMetric> racers;
  final String myUserId;
  final String followedUserId;
  final ValueChanged<String> onSelectRacer;
  final VoidCallback onClose;
  final bool showPlayerMeta;

  const RegattaFloatingLeaderboard({
    super.key,
    required this.racers,
    required this.myUserId,
    required this.followedUserId,
    required this.onSelectRacer,
    required this.onClose,
    this.showPlayerMeta = false,
  });

  @override
  ConsumerState<RegattaFloatingLeaderboard> createState() => _RegattaFloatingLeaderboardState();
}

/// Calcule l'offset de scroll permettant de centrer la ligne du joueur dans le tableau.
double computeFloatingLeaderboardFollowOffset({
  required int targetIndex,
  required double itemExtent,
  required double viewportExtent,
  required double maxScrollExtent,
  double topPadding = 4.0,
}) {
  if (targetIndex < 0 || maxScrollExtent <= 0) return 0.0;
  final itemCenter = topPadding + (targetIndex * itemExtent) + (itemExtent * 0.5);
  final desired = itemCenter - (viewportExtent * 0.5);
  return desired.clamp(0.0, maxScrollExtent).toDouble();
}

class _RegattaFloatingLeaderboardState extends ConsumerState<RegattaFloatingLeaderboard> {
  static const double _rowExtent = 30.0;
  static const double _listVerticalPadding = 4.0;

  final ScrollController _scrollController = ScrollController();
  double _left = 12.0;
  double _top = 56.0;
  int _lastScrolledIndex = -1;
  int _lastScrolledCount = -1;
  bool _wasFollowing = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  int _findTrackedPlayerIndex(List<LiveRacerMetric> sorted) {
    final myNorm = widget.myUserId.trim().toLowerCase();
    if (myNorm.isNotEmpty) {
      final idx = sorted.indexWhere((r) => r.userId.trim().toLowerCase() == myNorm);
      if (idx >= 0) return idx;
    }
    final followedNorm = widget.followedUserId.trim().toLowerCase();
    if (followedNorm.isNotEmpty) {
      return sorted.indexWhere((r) => r.userId.trim().toLowerCase() == followedNorm);
    }
    return -1;
  }

  void _scheduleFollowScroll({
    required bool isFollowing,
    required int targetIndex,
    required int totalCount,
  }) {
    final justEnabled = isFollowing && !_wasFollowing;
    _wasFollowing = isFollowing;
    if (!isFollowing || targetIndex < 0) {
      if (!isFollowing) {
        _lastScrolledIndex = -1;
        _lastScrolledCount = -1;
      }
      return;
    }
    if (!justEnabled &&
        targetIndex == _lastScrolledIndex &&
        totalCount == _lastScrolledCount) {
      return;
    }
    _lastScrolledIndex = targetIndex;
    _lastScrolledCount = totalCount;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (!position.hasViewportDimension || position.maxScrollExtent <= 0) return;
      final targetOffset = computeFloatingLeaderboardFollowOffset(
        targetIndex: targetIndex,
        itemExtent: _rowExtent,
        viewportExtent: position.viewportDimension,
        maxScrollExtent: position.maxScrollExtent,
        topPadding: _listVerticalPadding,
      );
      if ((targetOffset - position.pixels).abs() < 1.0) return;
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isFollowingPlayer = ref.watch(
      regattaPreferencesProvider.select((p) => p.followPlayerInFloatingLeaderboard),
    );
    final dedupMap = <String, LiveRacerMetric>{};
    for (final r in widget.racers) {
      final key = r.userId.trim().toLowerCase();
      if (key.isEmpty) continue;
      final existing = dedupMap[key];
      if (existing == null || compareRacersForRanking(r, existing) < 0) {
        dedupMap[key] = r;
      }
    }
    final sorted = dedupMap.values.toList()..sort(compareRacersForRanking);

    final leader = sorted.isNotEmpty ? sorted.first : null;
    final trackedIndex = _findTrackedPlayerIndex(sorted);
    _scheduleFollowScroll(
      isFollowing: isFollowingPlayer,
      targetIndex: trackedIndex,
      totalCount: sorted.length,
    );

    return Positioned(
      left: _left,
      top: _top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          key: const Key('floating_leaderboard_card'),
          width: widget.showPlayerMeta ? 324 : 272,
          constraints: const BoxConstraints(maxHeight: 260),
          decoration: BoxDecoration(
            color: const Color(0xFF0A1426).withOpacity(0.56),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cyan.withOpacity(0.45), width: 1.1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.30),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // En-tête déplaçable
              GestureDetector(
                onPanUpdate: (details) {
                  setState(() {
                    _left = (_left + details.delta.dx).clamp(4.0, 260.0);
                    _top = (_top + details.delta.dy).clamp(4.0, 340.0);
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10203A).withOpacity(0.62),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                    border: Border(
                      bottom: BorderSide(color: AppColors.cyan.withOpacity(0.25)),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.drag_indicator, color: Colors.white38, size: 15),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          i18n.t('race_leaderboard_title', {'count': sorted.length}),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Tooltip(
                        message: i18n.t(
                          isFollowingPlayer
                              ? 'race_leaderboard_follow_me_on'
                              : 'race_leaderboard_follow_me_off',
                        ),
                        child: InkWell(
                          key: const Key('floating_leaderboard_follow_toggle'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            ref
                                .read(regattaPreferencesProvider.notifier)
                                .toggleFollowPlayerInFloatingLeaderboard();
                          },
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: isFollowingPlayer
                                  ? AppColors.cyan.withOpacity(0.22)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: isFollowingPlayer
                                    ? AppColors.cyan.withOpacity(0.75)
                                    : Colors.transparent,
                                width: 1,
                              ),
                            ),
                            child: Icon(
                              isFollowingPlayer
                                  ? Icons.my_location
                                  : Icons.location_searching,
                              color: isFollowingPlayer ? AppColors.cyan : Colors.white54,
                              size: 15,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: widget.onClose,
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close, color: Colors.white70, size: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    i18n.t('race_leaderboard_waiting'),
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    controller: _scrollController,
                    shrinkWrap: true,
                    itemExtent: _rowExtent,
                    padding: const EdgeInsets.symmetric(vertical: _listVerticalPadding),
                    itemCount: sorted.length,
                    itemBuilder: (context, index) {
                      final r = sorted[index];
                      final rNorm = r.userId.trim().toLowerCase();
                      final isMe = rNorm.isNotEmpty && rNorm == widget.myUserId.trim().toLowerCase();
                      final isFollowed = rNorm.isNotEmpty && rNorm == widget.followedUserId.trim().toLowerCase();
                      final isReady = r.ready && r.connectionState != 'CONNECTED';
                      final primaryValue = formatLeaderboardPrimaryValue(r);
                      final gapValue = leader != null
                          ? formatLeaderboardGapValue(
                              racer: r,
                              leader: leader,
                              index: index,
                              firstLabel: i18n.t('race_leaderboard_first'),
                            )
                          : '';

                      return InkWell(
                        onTap: () => widget.onSelectRacer(r.userId),
                        child: Container(
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: isMe
                                ? AppColors.cyan.withOpacity(0.16)
                                : (isFollowed ? AppColors.yellow.withOpacity(0.12) : Colors.transparent),
                            border: Border(
                              left: BorderSide(
                                color: isMe
                                    ? AppColors.cyan
                                    : (isFollowed ? AppColors.yellow : Colors.transparent),
                                width: 3,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 20,
                                child: Text(
                                  '${index + 1}',
                                  style: TextStyle(
                                    color: index == 0 ? AppColors.yellow : Colors.white70,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                              Container(
                                width: 7,
                                height: 7,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isReady ? AppColors.green : AppColors.orange,
                                ),
                              ),
                              if (r.isBot)
                                const Padding(
                                  padding: EdgeInsets.only(right: 4),
                                  child: Text('🤖', style: TextStyle(fontSize: 11)),
                                ),
                              if (r.isSimulated)
                                Container(
                                  margin: const EdgeInsets.only(right: 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981).withOpacity(0.25),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: const Color(0xFF34D399).withOpacity(0.6)),
                                  ),
                                  child: Text(
                                    i18n.t('race_badge_test'),
                                    style: const TextStyle(
                                      color: Color(0xFF34D399),
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        isMe ? i18n.t('race_leaderboard_you', {'name': r.name}) : r.name,
                                        style: TextStyle(
                                          color: isMe ? AppColors.cyan : Colors.white,
                                          fontSize: 11,
                                          fontWeight: isMe ? FontWeight.w900 : FontWeight.w600,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (widget.showPlayerMeta)
                                      _buildPlayerMetaBadge(r),
                                  ],
                                ),
                              ),
                              Text(
                                primaryValue,
                                style: TextStyle(
                                  color: r.isAbandoned
                                      ? AppColors.orange
                                      : (r.isFinished ? AppColors.green : Colors.white),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 46,
                                child: Text(
                                  gapValue,
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    color: index == 0 && !r.isAbandoned ? AppColors.yellow : Colors.white54,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerMetaBadge(LiveRacerMetric r) {
    final flag = countryToFlagEmoji(r.country);
    final gender = normalizeRacerGender(r.gender);
    final ageCat = resolveRacerAgeCategory(
      ageCategory: r.ageCategory,
      birthYear: r.birthYear,
    );
    if (flag == null && gender == null && ageCat == null) {
      return const SizedBox.shrink();
    }

    final parts = <Widget>[
      const Text(
        ' (',
        style: TextStyle(color: Colors.white54, fontSize: 9.5, fontWeight: FontWeight.w600),
      ),
    ];

    bool needSpace = false;
    if (flag != null) {
      parts.add(Text(flag, style: const TextStyle(fontSize: 10.5)));
      needSpace = true;
    }
    if (gender != null) {
      if (needSpace) parts.add(const SizedBox(width: 2));
      final IconData iconData;
      final Color iconColor;
      switch (gender) {
        case RacerGenderKind.male:
          iconData = Icons.male;
          iconColor = const Color(0xFF38BDF8);
          break;
        case RacerGenderKind.female:
          iconData = Icons.female;
          iconColor = const Color(0xFFF472B6);
          break;
        case RacerGenderKind.other:
          iconData = Icons.person_outline;
          iconColor = Colors.white70;
          break;
      }
      parts.add(Icon(iconData, size: 12, color: iconColor));
      needSpace = true;
    }
    if (ageCat != null) {
      if (needSpace) parts.add(const SizedBox(width: 2));
      parts.add(
        Text(
          ageCat,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }
    parts.add(
      const Text(
        ')',
        style: TextStyle(color: Colors.white54, fontSize: 9.5, fontWeight: FontWeight.w600),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: parts,
      ),
    );
  }
}
