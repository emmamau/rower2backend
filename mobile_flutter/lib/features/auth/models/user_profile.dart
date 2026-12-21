import '../../race/models/regatta_preferences.dart';
import 'duel_preferences.dart';

enum LeagueTier {
  bronze,
  silver,
  gold;

  String get i18nKey {
    switch (this) {
      case LeagueTier.bronze:
        return 'league_bronze';
      case LeagueTier.silver:
        return 'league_silver';
      case LeagueTier.gold:
        return 'league_gold';
    }
  }

  String get displayName {
    switch (this) {
      case LeagueTier.bronze:
        return 'Bronze';
      case LeagueTier.silver:
        return 'Argent';
      case LeagueTier.gold:
        return 'Or';
    }
  }

  String get badgeEmoji {
    switch (this) {
      case LeagueTier.bronze:
        return '🥉';
      case LeagueTier.silver:
        return '🥈';
      case LeagueTier.gold:
        return '🥇';
    }
  }

  static LeagueTier fromString(String? val) {
    final clean = (val ?? '').toUpperCase();
    if (clean.contains('GOLD') ||
        clean.contains('OR') ||
        clean.contains('DIAMOND') ||
        clean.contains('DIAMANT') ||
        clean.contains('PLATINUM') ||
        clean.contains('PLATINE')) {
      return LeagueTier.gold;
    }
    if (clean.contains('SILVER') || clean.contains('ARGENT')) return LeagueTier.silver;
    return LeagueTier.bronze;
  }

  static LeagueTier fromPoints(int points) {
    if (points >= 300) return LeagueTier.gold;
    if (points >= 100) return LeagueTier.silver;
    return LeagueTier.bronze;
  }
}

class UserProfile {
  final String id;
  final String login;
  final String name;
  final String email;
  final LeagueTier league;
  final int leaguePoints;
  final int totalRaces;
  final int totalWins;
  final int podiums;
  final int? bestRank;
  final int? lastRank;
  final int duelsWon;
  final int duelsLost;
  final int duelsDrawn;
  final int duelPoints;
  final bool isSubscriber;
  final bool isAdmin;
  final bool isTester;
  final bool testModeEnabled;
  final String subscriptionTier;
  final String? promoCodeUsed;
  final String? trialTier;
  final DateTime? trialExpiresAt;
  final bool isTrialActive;
  final String? deviceToken;
  final KayakCustomization kayakCustomization;
  final DuelPreferences duelPreferences;
  final bool allowFriendRequests;
  final RegattaPreferences? regattaPreferences;

  const UserProfile({
    required this.id,
    required this.login,
    required this.name,
    this.email = '',
    this.league = LeagueTier.bronze,
    this.leaguePoints = 0,
    this.totalRaces = 0,
    this.totalWins = 0,
    this.podiums = 0,
    this.bestRank,
    this.lastRank,
    this.duelsWon = 0,
    this.duelsLost = 0,
    this.duelsDrawn = 0,
    this.duelPoints = 0,
    this.isSubscriber = false,
    this.isAdmin = false,
    this.isTester = false,
    this.testModeEnabled = false,
    this.subscriptionTier = 'free',
    this.promoCodeUsed,
    this.trialTier,
    this.trialExpiresAt,
    this.isTrialActive = false,
    this.deviceToken,
    this.kayakCustomization = const KayakCustomization(),
    this.duelPreferences = const DuelPreferences(),
    this.allowFriendRequests = true,
    this.regattaPreferences,
  });

  /// Nom d'affichage prioritaire (login du compte sans jamais d'ID technique)
  String get displayPseudo => login.isNotEmpty ? login : name;

  /// Autorisation d'utiliser le rameur virtuel (Mode Test activé sur la plateforme + compte testeur)
  bool get canUseVirtualRower => isTester && testModeEnabled;

  /// Vue 3D ouverte à tous en Hot Start (monétisation sur décors, stats, salons et duels)
  bool get canAccess3DView => true;

  /// Identifiants d'offres éligibles au choix de la ville / du décor 3D
  static const Set<String> _sceneryEligibleTiers = {
    'competitor',
    'intermediate',
    'standard',
    'club',
    'club_elite',
    'premium',
    'pro',
    'elite_pro',
  };

  /// Règle centralisée : l'utilisateur peut choisir la ville / le décor 3D
  /// lors de la création d'un salon privé ou d'un duel s'il dispose de
  /// l'offre Compète ou Club Elite (ou essai actif sur l'une de ces offres),
  /// ou s'il est administrateur.
  bool get canChooseEnvironment {
    if (isAdmin) return true;
    final tier = subscriptionTier.trim().toLowerCase();
    if (_sceneryEligibleTiers.contains(tier)) return true;
    final trial = (trialTier ?? '').trim().toLowerCase();
    final trialValid = isTrialActive ||
        (trialExpiresAt != null && trialExpiresAt!.isAfter(DateTime.now()));
    if (trialValid && _sceneryEligibleTiers.contains(trial)) return true;
    return isSubscriber;
  }

  /// Alias lisible de [canChooseEnvironment].
  bool get canSelectCity => canChooseEnvironment;

  UserProfile copyWith({
    String? id,
    String? login,
    String? name,
    String? email,
    LeagueTier? league,
    int? leaguePoints,
    int? totalRaces,
    int? totalWins,
    int? podiums,
    int? bestRank,
    int? lastRank,
    int? duelsWon,
    int? duelsLost,
    int? duelsDrawn,
    int? duelPoints,
    bool? isSubscriber,
    bool? isAdmin,
    bool? isTester,
    bool? testModeEnabled,
    String? subscriptionTier,
    String? promoCodeUsed,
    String? trialTier,
    DateTime? trialExpiresAt,
    bool? isTrialActive,
    String? deviceToken,
    KayakCustomization? kayakCustomization,
    DuelPreferences? duelPreferences,
    bool? allowFriendRequests,
    RegattaPreferences? regattaPreferences,
  }) {
    return UserProfile(
      id: id ?? this.id,
      login: login ?? this.login,
      name: name ?? this.name,
      email: email ?? this.email,
      league: league ?? this.league,
      leaguePoints: leaguePoints ?? this.leaguePoints,
      totalRaces: totalRaces ?? this.totalRaces,
      totalWins: totalWins ?? this.totalWins,
      podiums: podiums ?? this.podiums,
      bestRank: bestRank ?? this.bestRank,
      lastRank: lastRank ?? this.lastRank,
      duelsWon: duelsWon ?? this.duelsWon,
      duelsLost: duelsLost ?? this.duelsLost,
      duelsDrawn: duelsDrawn ?? this.duelsDrawn,
      duelPoints: duelPoints ?? this.duelPoints,
      isSubscriber: isSubscriber ?? this.isSubscriber,
      isAdmin: isAdmin ?? this.isAdmin,
      isTester: isTester ?? this.isTester,
      testModeEnabled: testModeEnabled ?? this.testModeEnabled,
      subscriptionTier: subscriptionTier ?? this.subscriptionTier,
      promoCodeUsed: promoCodeUsed ?? this.promoCodeUsed,
      trialTier: trialTier ?? this.trialTier,
      trialExpiresAt: trialExpiresAt ?? this.trialExpiresAt,
      isTrialActive: isTrialActive ?? this.isTrialActive,
      deviceToken: deviceToken ?? this.deviceToken,
      kayakCustomization: kayakCustomization ?? this.kayakCustomization,
      duelPreferences: duelPreferences ?? this.duelPreferences,
      allowFriendRequests: allowFriendRequests ?? this.allowFriendRequests,
      regattaPreferences: regattaPreferences ?? this.regattaPreferences,
    );
  }

  factory UserProfile.fromMap(Map<String, dynamic> map, {String? deviceToken}) {
    final userMap = map['user'] is Map ? Map<String, dynamic>.from(map['user'] as Map) : map;

    final rawLogin = userMap['login']?.toString() ?? userMap['id']?.toString() ?? '';
    final rawName = userMap['name']?.toString() ?? rawLogin;
    final rawLeague = userMap['currentLeague']?.toString() ?? userMap['league']?.toString();
    final pts = userMap['points'] is num ? (userMap['points'] as num).toInt() : 0;
    final rawTier = (userMap['subscriptionTier'] ?? userMap['subscription_tier'] ?? '').toString().trim().toLowerCase();
    final rawIsSub = userMap['isSubscriber'] == true ||
        userMap['is_subscriber'] == true ||
        (rawTier.isNotEmpty && rawTier != 'free' && rawTier != 'none');
    final resolvedTier = rawTier.isNotEmpty ? rawTier : (rawIsSub ? 'competitor' : 'free');

    final rawKayak = userMap['kayakCustomization'] ?? userMap['kayak'];
    final rawDuelPrefs = userMap['duelPreferences'];
    final rawRegattaPrefs = userMap['regattaPreferences'];

    return UserProfile(
      id: userMap['id']?.toString() ?? rawLogin,
      login: rawLogin,
      name: rawName,
      email: userMap['email']?.toString() ?? '',
      league: LeagueTier.fromString(rawLeague),
      leaguePoints: pts,
      totalRaces: userMap['totalRaces'] is num ? (userMap['totalRaces'] as num).toInt() : 0,
      totalWins: userMap['totalWins'] is num ? (userMap['totalWins'] as num).toInt() : 0,
      podiums: userMap['podiums'] is num ? (userMap['podiums'] as num).toInt() : 0,
      bestRank: userMap['bestRank'] is num ? (userMap['bestRank'] as num).toInt() : null,
      lastRank: userMap['lastRank'] is num ? (userMap['lastRank'] as num).toInt() : null,
      duelsWon: userMap['duelsWon'] is num ? (userMap['duelsWon'] as num).toInt() : 0,
      duelsLost: userMap['duelsLost'] is num ? (userMap['duelsLost'] as num).toInt() : 0,
      duelsDrawn: userMap['duelsDrawn'] is num ? (userMap['duelsDrawn'] as num).toInt() : 0,
      duelPoints: userMap['duelPoints'] is num ? (userMap['duelPoints'] as num).toInt() : 0,
      isSubscriber: rawIsSub,
      isAdmin: userMap['isAdmin'] == true || userMap['is_admin'] == true,
      isTester: userMap['isTester'] == true || userMap['is_tester'] == true,
      testModeEnabled: map['testModeEnabled'] == true ||
          userMap['testModeEnabled'] == true ||
          userMap['test_mode_enabled'] == true,
      subscriptionTier: resolvedTier,
      promoCodeUsed: userMap['promoCodeUsed']?.toString(),
      trialTier: userMap['trialTier']?.toString(),
      trialExpiresAt: userMap['trialExpiresAt'] != null
          ? DateTime.tryParse(userMap['trialExpiresAt'].toString())
          : null,
      isTrialActive: userMap['isTrialActive'] == true,
      deviceToken: deviceToken ?? userMap['deviceToken']?.toString(),
      kayakCustomization: rawKayak is Map
          ? KayakCustomization.fromMap(Map<String, dynamic>.from(rawKayak))
          : const KayakCustomization(),
      duelPreferences: rawDuelPrefs is Map
          ? DuelPreferences.fromMap(Map<String, dynamic>.from(rawDuelPrefs))
          : const DuelPreferences(),
      allowFriendRequests: userMap['allowFriendRequests'] != false &&
          userMap['allow_friend_requests'] != false,
      regattaPreferences: rawRegattaPrefs is Map
          ? RegattaPreferences.fromMap(Map<String, dynamic>.from(rawRegattaPrefs))
          : null,
    );
  }
}
