import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_config.dart';
import '../storage/secure_storage_service.dart';

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  return ApiClient(storage);
});

class ApiClient {
  final SecureStorageService _storage;
  late final Dio _dio;

  ApiClient(this._storage) {
    _dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.defaultBaseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Utiliser l'URL dynamique personnalisée si définie
          final customUrl = await _storage.getCustomApiUrl();
          if (customUrl != null && customUrl.isNotEmpty) {
            options.baseUrl = AppConfig.sanitizeUrl(customUrl);
          }

          final path = options.path;
          final jwtToken = await _storage.getJwtToken();
          final deviceToken = await _storage.getDeviceToken();
          final deviceId = await _storage.getOrCreateDeviceId();

          // Signature HMAC Flutter pour le bouclier anti-triche backend
          options.headers['x-device-id'] = deviceId;
          options.headers['x-flutter-signature'] = AppConfig.generateFlutterSignature(deviceId);
          options.headers['x-client-platform'] = 'mobile';

          // Injection des jetons selon la destination de la route
          if (path.contains('/boost') || path.contains('/api/garmin/')) {
            if (deviceToken != null && deviceToken.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $deviceToken';
              options.headers['X-Device-Token'] = deviceToken;
            } else if (jwtToken != null && jwtToken.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $jwtToken';
            }
          } else if (path.contains('/api/rooms/')) {
            // Priorité au JWT utilisateur pour éviter un 401 si le deviceToken montre est expiré/désynchronisé
            if (jwtToken != null && jwtToken.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $jwtToken';
            } else if (deviceToken != null && deviceToken.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $deviceToken';
            }
            if (deviceToken != null && deviceToken.isNotEmpty) {
              options.headers['X-Device-Token'] = deviceToken;
            }
          } else {
            if (jwtToken != null && jwtToken.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $jwtToken';
            }
            if (deviceToken != null &&
                deviceToken.isNotEmpty &&
                (path.contains('/api/v1/races/private') ||
                    path.contains('/api/v1/telemetry'))) {
              options.headers['X-Device-Token'] = deviceToken;
            }
          }

          return handler.next(options);
        },
        onError: (DioException e, handler) {
          // Log ou gestion globale des erreurs réseau transitoires
          return handler.next(e);
        },
      ),
    );
  }

  Dio get rawDio => _dio;

  /// Convertit une erreur Dio/réseau en message utilisateur clair et localisé (sans DioException brut).
  static String extractUserFriendlyError(
    Object error, {
    required String Function(String key) tr,
  }) {
    if (error is DioException) {
      final status = error.response?.statusCode;
      final data = error.response?.data;
      if (data is Map) {
        final msg = data['message'] ?? data['error'];
        if (msg is String && msg.trim().isNotEmpty) {
          if (status == 401 && msg.toLowerCase().contains('devicetoken')) {
            return tr('err_unauthorized_room');
          }
          return msg.trim();
        }
      }
      switch (status) {
        case 401:
          return tr('err_unauthorized_room');
        case 403:
          return tr('err_forbidden_room');
        case 404:
          return tr('err_room_not_found');
        case 409:
          return tr('err_room_conflict');
        case 410:
          return tr('err_room_closed');
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError) {
        return tr('err_network_generic');
      }
      return tr('err_generic_retry');
    }
    return tr('err_generic_retry');
  }

  /// Met à jour l'URL de base du backend
  Future<void> updateBaseUrl(String newUrl) async {
    final sanitized = AppConfig.sanitizeUrl(newUrl);
    await _storage.saveCustomApiUrl(sanitized);
    _dio.options.baseUrl = sanitized;
  }

  Future<String> getEffectiveBaseUrl() async {
    final customUrl = await _storage.getCustomApiUrl();
    if (customUrl != null && customUrl.isNotEmpty) {
      return AppConfig.sanitizeUrl(customUrl);
    }
    return AppConfig.defaultBaseUrl;
  }

  // ==========================================
  // AUTHENTIFICATION & CODE UNIQUE 5 CARACTÈRES
  // ==========================================

  /// Connexion membre avec mot de passe (POST /api/auth/login)
  Future<Response> login(String login, String password, {String? deviceId}) async {
    return _dio.post(
      '/api/auth/login',
      data: {
        'login': login.trim(),
        'password': password,
        'deviceId': deviceId,
      },
    );
  }

  /// Inscription d'un nouveau compte client (POST /api/user/register)
  Future<Response> registerUser(Map<String, dynamic> payload) async {
    return _dio.post('/api/user/register', data: payload);
  }

  /// Demande de réinitialisation de mot de passe (POST /api/user/forgot-password)
  Future<Response> forgotPassword(String emailOrLogin, {String? language}) async {
    return _dio.post(
      '/api/user/forgot-password',
      data: {
        'emailOrLogin': emailOrLogin.trim(),
        if (language != null) 'language': language,
      },
    );
  }

  /// Réinitialisation du mot de passe avec jeton (POST /api/user/reset-password)
  Future<Response> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    return _dio.post(
      '/api/user/reset-password',
      data: {
        'token': token.trim(),
        'newPassword': newPassword,
      },
    );
  }

  /// Mise à jour de la personnalisation du kayak 2D (PUT /api/user/kayak)
  Future<Response> updateKayakCustomization({
    required String userId,
    required Map<String, dynamic> kayakCustomization,
  }) async {
    return _dio.put(
      '/api/user/kayak',
      data: {
        'userId': userId,
        'kayakCustomization': kayakCustomization,
      },
    );
  }

  /// Profil et statistiques du joueur (GET /api/user/profile/:userId)
  Future<Response> getUserProfile(String userId) async {
    return _dio.get('/api/user/profile/${Uri.encodeComponent(userId)}');
  }

  /// Mise à jour des préférences régate & lignes d'eau (PUT /api/user/regatta-preferences)
  Future<Response> updateRegattaPreferences({
    required String userId,
    required Map<String, dynamic> regattaPreferences,
  }) async {
    return _dio.put(
      '/api/user/regatta-preferences',
      data: {
        'userId': userId,
        'regattaPreferences': regattaPreferences,
      },
    );
  }

  /// Récupère les préférences et disponibilités duel (GET /api/duels/preferences/:userId)
  Future<Response> getDuelPreferences(String userId) async {
    return _dio.get('/api/duels/preferences/${Uri.encodeComponent(userId)}');
  }

  /// Met à jour les préférences et disponibilités duel (PUT /api/duels/preferences)
  Future<Response> updateDuelPreferences({
    required String userId,
    required Map<String, dynamic> duelPreferences,
  }) async {
    return _dio.put(
      '/api/duels/preferences',
      data: {
        'userId': userId,
        'duelPreferences': duelPreferences,
      },
    );
  }

  /// Classement général des joueurs (GET /api/user/leaderboard)
  Future<Response> getGeneralLeaderboard({
    String? country,
    String? gender,
    String? ageCategory,
    String? league,
    String? sortBy,
  }) async {
    return _dio.get(
      '/api/user/leaderboard',
      queryParameters: {
        if (country != null && country.isNotEmpty && country != 'all') 'country': country,
        if (gender != null && gender.isNotEmpty && gender != 'all') 'gender': gender,
        if (ageCategory != null && ageCategory.isNotEmpty && ageCategory != 'all') 'ageCategory': ageCategory,
        if (league != null && league.isNotEmpty && league != 'all') 'league': league,
        if (sortBy != null && sortBy.isNotEmpty) 'sortBy': sortBy,
      },
    );
  }

  /// Classement des duels 1v1 (GET /api/duels/leaderboard)
  Future<Response> getDuelLeaderboard({
    String? country,
    String? gender,
    String? category,
    bool includeAll = false,
  }) async {
    return _dio.get(
      '/api/duels/leaderboard',
      queryParameters: {
        if (country != null && country.isNotEmpty && country != 'all') 'country': country,
        if (gender != null && gender.isNotEmpty && gender != 'all') 'gender': gender,
        if (category != null && category.isNotEmpty && category != 'all') 'category': category,
        if (includeAll) 'includeAll': 'true',
      },
    );
  }

  /// Chasse aux balises : envoie les watts de chaque balise attrapée (POST /api/buoy-game/scores).
  Future<Response> submitBuoyRun(List<List<int>> levels) async {
    return _dio.post('/api/buoy-game/scores', data: {'levels': levels});
  }

  /// Chasse aux balises : top 100 et rang du joueur (GET /api/buoy-game/leaderboard).
  Future<Response> getBuoyLeaderboard() async {
    return _dio.get('/api/buoy-game/leaderboard');
  }

  /// Statistiques détaillées et historique de courses (GET /api/user/statistics/:userId)
  Future<Response> getUserStatistics(
    String userId, {
    bool filterDemographic = false,
  }) async {
    return _dio.get(
      '/api/user/statistics/${Uri.encodeComponent(userId.trim())}',
      queryParameters: {
        if (filterDemographic) 'filterDemographic': 'true',
      },
    );
  }

  /// Demande de génération d'un Code Unique 5 caractères (POST /api/session/code)
  Future<Response> requestSessionCode({
    required String type,
    String? userId,
    String? roomId,
    String? playerName,
  }) async {
    return _dio.post(
      '/api/session/code',
      data: {
        'type': type,
        'userId': userId,
        'roomId': roomId,
        'playerName': playerName,
      },
    );
  }

  /// Résolution d'un Code Unique 5 caractères par le mobile (POST /api/session/claim)
  Future<Response> claimSessionCode({
    required String code,
    required String deviceId,
    String? pseudo,
  }) async {
    return _dio.post(
      '/api/session/claim',
      data: {
        'code': code.trim().toUpperCase(),
        'deviceId': deviceId,
        'pseudo': pseudo,
        'playerName': pseudo,
      },
    );
  }

  /// Vérifie le statut d'appairage Garmin (GET /api/garmin/pairing-status)
  Future<Response> getGarminPairingStatus({
    String? userId,
    String? pairingCode,
    String? deviceToken,
  }) async {
    return _dio.get(
      '/api/garmin/pairing-status',
      queryParameters: {
        if (userId != null && userId.isNotEmpty) 'userId': userId,
        if (pairingCode != null && pairingCode.isNotEmpty) 'pairingCode': pairingCode,
        if (deviceToken != null && deviceToken.isNotEmpty) 'deviceToken': deviceToken,
      },
    );
  }

  /// Révoque l'appairage montre Garmin (POST /api/garmin/reset)
  Future<Response> resetGarminPairing({
    String? deviceToken,
    String? userId,
  }) async {
    return _dio.post(
      '/api/garmin/reset',
      data: {
        if (deviceToken != null && deviceToken.isNotEmpty) 'deviceToken': deviceToken,
        if (userId != null && userId.isNotEmpty) 'userId': userId,
      },
    );
  }

  /// Force l'envoi / la mise à disposition du code PIN d'un salon privé vers la montre Garmin appairée
  /// (POST /api/rooms/:identifier/push-pin)
  Future<Response> pushPinToPrivateRoom({
    required String identifier,
    String? userId,
    String? deviceToken,
  }) async {
    final cleanId = Uri.encodeComponent(identifier.trim());
    return _dio.post(
      '/api/rooms/$cleanId/push-pin',
      data: {
        if (userId != null && userId.isNotEmpty) 'userId': userId,
        if (deviceToken != null && deviceToken.isNotEmpty)
          'deviceToken': deviceToken,
      },
      options: Options(
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 8),
      ),
    );
  }

  // ==========================================
  // COURSE PUBLIQUE
  // ==========================================

  /// Récupère l'état de la prochaine course publique (GET /api/race/next)
  Future<Response> getNextPublicRace() async {
    return _dio.get('/api/race/next');
  }

  /// Récupère l'état d'affichage du marquage immergé 3D `rowerrace.com` (GET /api/race/water-branding)
  Future<Response> getWaterBrandingSettings() async {
    return _dio.get('/api/race/water-branding');
  }

  /// Rejoint la course publique en attente ou en cours (POST /api/race/join)
  Future<Response> joinPublicRace({
    required String userId,
    required String userName,
    required String deviceId,
    String? deviceToken,
    String action = 'join',
  }) async {
    return _dio.post(
      '/api/race/join',
      data: {
        'userId': userId,
        'userName': userName,
        'deviceId': deviceId,
        'deviceToken': deviceToken,
        'action': action,
      },
    );
  }

  // ==========================================
  // SALONS PRIVÉS & GESTION READY
  // ==========================================

  /// Récupère les détails d'un salon privé (GET /api/v1/races/private/:id)
  Future<Response> getPrivateRace(String identifier) async {
    return _dio.get('/api/v1/races/private/${Uri.encodeComponent(identifier.trim())}');
  }

  /// Récupère les quotas de création de salons privés (GET /api/v1/races/private/limits)
  Future<Response> getRoomCreationLimits({
    String? hostUserId,
    String? deviceToken,
  }) async {
    return _dio.get(
      '/api/v1/races/private/limits',
      queryParameters: {
        if (hostUserId != null && hostUserId.isNotEmpty) 'hostUserId': hostUserId,
        if (deviceToken != null && deviceToken.isNotEmpty) 'deviceToken': deviceToken,
      },
    );
  }

  /// Crée un nouveau salon privé (POST /api/v1/races/private)
  Future<Response> createPrivateRace(Map<String, dynamic> payload) async {
    return _dio.post('/api/v1/races/private', data: payload);
  }

  /// Liste les salons privés de l'utilisateur (GET /api/v1/races/private)
  Future<Response> listPrivateRaces({
    String? hostUserId,
    String? userId,
    bool activeOnly = false,
  }) async {
    return _dio.get(
      '/api/v1/races/private',
      queryParameters: {
        if (hostUserId != null && hostUserId.isNotEmpty) 'hostUserId': hostUserId,
        if (userId != null && userId.isNotEmpty) 'userId': userId,
        if (activeOnly) 'activeOnly': 'true',
      },
    );
  }

  /// Purge idempotente des salons privés et duels terminés, fermés ou dépassés
  Future<Response> cleanupPrivateRoomsAndDuels({
    required String userId,
    List<String>? codes,
  }) async {
    return _dio.post(
      '/api/v1/races/private/cleanup',
      data: {
        'userId': userId,
        if (codes != null && codes.isNotEmpty) 'codes': codes,
      },
    );
  }

  /// Ferme définitivement un salon privé (DELETE /api/v1/races/private/:identifier)
  Future<Response> closePrivateRace(
    String identifier, {
    required String hostUserId,
  }) async {
    return _dio.delete(
      '/api/v1/races/private/${Uri.encodeComponent(identifier.trim())}',
      queryParameters: {'hostUserId': hostUserId},
    );
  }

  /// Recherche authentifiée de joueurs par pseudo (GET /api/users/search?q=...)
  Future<Response> searchUsersByPseudo(
    String query, {
    int limit = 10,
    bool friendsOnly = false,
  }) async {
    return _dio.get(
      '/api/users/search',
      queryParameters: {
        'q': query.trim(),
        'limit': limit,
        if (friendsOnly) 'friendsOnly': 'true',
      },
    );
  }

  /// Envoie des invitations par pseudo ou e-mail pour un salon privé (POST /api/rooms/:identifier/invite)
  Future<Response> sendRoomInvitations(
    String identifier, {
    required String hostUserId,
    List<String> emails = const [],
    List<String>? invitees,
    bool includeCalendarInvite = true,
    String lang = 'fr',
  }) async {
    final effectiveInvitees = invitees ?? emails;
    return _dio.post(
      '/api/rooms/${Uri.encodeComponent(identifier.trim())}/invite',
      data: {
        'hostUserId': hostUserId,
        'invitees': effectiveInvitees,
        'emails': effectiveInvitees.where((v) => v.contains('@')).toList(),
        'includeCalendarInvite': includeCalendarInvite,
        'lang': lang,
      },
    );
  }

  /// Active ou désactive l'approbation manuelle des participants
  Future<Response> toggleApprovalRequirement(
    String identifier, {
    required String hostUserId,
    required bool requireApproval,
  }) async {
    return _dio.post(
      '/api/v1/races/private/${Uri.encodeComponent(identifier.trim())}/toggle-approval',
      data: {
        'hostUserId': hostUserId,
        'requireApproval': requireApproval,
      },
    );
  }

  /// Approuve ou refuse un participant en attente
  Future<Response> approveParticipant(
    String identifier, {
    required String hostUserId,
    required String targetUserId,
    required bool approve,
  }) async {
    return _dio.post(
      '/api/v1/races/private/${Uri.encodeComponent(identifier.trim())}/approve-participant',
      data: {
        'hostUserId': hostUserId,
        'targetUserId': targetUserId,
        'approve': approve,
      },
    );
  }

  // ==========================================
  // DUELS 1V1
  // ==========================================

  /// Recherche des adversaires disponibles sur un créneau (GET /api/duels/available-players)
  Future<Response> getAvailableDuelPlayers({
    required String slotStart,
    String? slotEnd,
    int? durationMinutes,
    String? requesterId,
    String? league,
    String? country,
    String? gender,
    bool friendsOnly = false,
  }) async {
    return _dio.get(
      '/api/duels/available-players',
      queryParameters: {
        'slotStart': slotStart,
        if (slotEnd != null && slotEnd.isNotEmpty) 'slotEnd': slotEnd,
        if (durationMinutes != null) 'durationMinutes': durationMinutes,
        if (requesterId != null && requesterId.isNotEmpty) 'userId': requesterId,
        if (league != null && league != 'all') 'league': league,
        if (country != null && country.isNotEmpty && country != 'all') 'country': country,
        if (gender != null && gender != 'all') 'gender': gender,
        if (friendsOnly) 'friendsOnly': 'true',
      },
    );
  }

  /// Envoie un défi Duel 1v1 (POST /api/duels/challenge)
  Future<Response> createDuelChallenge(Map<String, dynamic> payload) async {
    return _dio.post('/api/duels/challenge', data: payload);
  }

  /// Récupère les défis Duel 1v1 de l'utilisateur (GET /api/duels/my-challenges)
  Future<Response> getMyDuelChallenges(String userId) async {
    return _dio.get(
      '/api/duels/my-challenges',
      queryParameters: {'userId': userId},
    );
  }

  /// Accepte ou refuse un défi Duel 1v1 (POST /api/duels/:challengeId/respond)
  Future<Response> respondToDuelChallenge(
    String challengeId, {
    required String userId,
    required String action,
  }) async {
    return _dio.post(
      '/api/duels/${Uri.encodeComponent(challengeId)}/respond',
      data: {'userId': userId, 'action': action},
    );
  }

  /// Annule un défi Duel 1v1 (POST /api/duels/:challengeId/cancel)
  Future<Response> cancelDuelChallenge(
    String challengeId, {
    required String userId,
  }) async {
    return _dio.post(
      '/api/duels/${Uri.encodeComponent(challengeId)}/cancel',
      data: {'userId': userId},
    );
  }

  /// Supprime définitivement un défi Duel 1v1 terminé/refusé/annulé (DELETE /api/duels/:challengeId)
  Future<Response> deleteDuelChallenge(
    String challengeId, {
    required String userId,
  }) async {
    return _dio.delete(
      '/api/duels/${Uri.encodeComponent(challengeId)}',
      queryParameters: {'userId': userId},
    );
  }

  /// Rejoint un salon privé par code (POST /api/rooms/join)
  Future<Response> joinRoom({
    required String code,
    required String userId,
    required String userName,
    String? deviceToken,
    String? pin,
    bool openOnly = false,
    bool ready = false,
  }) async {
    final cleanCode = code.trim();
    final data = <String, dynamic>{
      'code': cleanCode,
      'userId': userId,
      'userName': userName,
      'ready': ready,
      if (openOnly) 'openOnly': true,
      if (!openOnly && pin != null && pin.trim().isNotEmpty) 'pin': pin.trim(),
      if (!openOnly && deviceToken != null && deviceToken.trim().isNotEmpty)
        'deviceToken': deviceToken.trim(),
    };
    return _dio.post(
      '/api/rooms/join',
      data: data,
    );
  }

  /// Machine à états BLE : Notifie le serveur que le rameur est réveillé (READY: true)
  Future<Response> updateRoomReadyStatus({
    required String roomId,
    required bool ready,
    required String userId,
    String? deviceToken,
  }) async {
    return _dio.post(
      '/api/rooms/${Uri.encodeComponent(roomId.trim())}/status',
      data: {
        'ready': ready,
        'userId': userId,
        'deviceToken': deviceToken,
      },
    );
  }

  /// Quitte un salon privé (POST /api/rooms/leave)
  Future<Response> leaveRoom({
    required String roomId,
    required String userId,
    String? deviceToken,
    String? socketId,
    bool? detachOnly,
    bool? forceAbandon,
  }) async {
    return _dio.post(
      '/api/rooms/leave',
      data: {
        'roomId': roomId.trim(),
        'code': roomId.trim(),
        'userId': userId,
        'deviceToken': deviceToken,
        if (socketId != null && socketId.isNotEmpty) 'socketId': socketId,
        if (detachOnly != null) 'detachOnly': detachOnly,
        if (forceAbandon != null) 'forceAbandon': forceAbandon,
      },
    );
  }

  // ==========================================
  // TÉLÉMÉTRIE /BOOST (SYNCHRONISATION COURSE)
  // ==========================================

  /// Envoie un paquet de télémétrie coup par coup ou d'état final (POST /api/v1/telemetry)
  Future<Response> sendBoostTelemetry(Map<String, dynamic> payload) async {
    return _dio.post('/api/v1/telemetry', data: payload);
  }

  /// Classement complet d'une course (GET /api/races/:id/leaderboard)
  Future<Response> getRaceLeaderboard(String raceId) async {
    return _dio.get('/api/races/${Uri.encodeComponent(raceId.trim())}/leaderboard');
  }

  /// Démarre un salon privé (organisateur) (POST /api/rooms/:identifier/start)
  Future<Response> startPrivateRace(
    String identifier, {
    String? userId,
    int countdownSeconds = 15,
    String? botStartMode,
  }) async {
    return _dio.post(
      '/api/rooms/${Uri.encodeComponent(identifier.trim())}/start',
      data: {
        if (userId != null && userId.isNotEmpty) 'hostUserId': userId,
        if (userId != null && userId.isNotEmpty) 'userId': userId,
        'countdownSeconds': countdownSeconds,
        if (botStartMode != null && botStartMode.isNotEmpty) 'botStartMode': botStartMode,
      },
    );
  }

  /// Ajoute, met à jour ou retire les bots virtuels d'un salon privé (POST /api/race/bots)
  Future<Response> toggleSalonBots({
    required String raceId,
    required String userId,
    required int botCount,
    int? botMinPace,
    int? botMaxPace,
  }) async {
    return _dio.post(
      '/api/race/bots',
      data: {
        'enable': botCount > 0,
        'raceId': raceId.trim(),
        'userId': userId.trim(),
        'botCount': botCount,
        if (botMinPace != null) 'botMinPace': botMinPace,
        if (botMaxPace != null) 'botMaxPace': botMaxPace,
      },
    );
  }

  /// Arrête une course active (organisateur/admin) (POST /api/race/stop)
  Future<Response> stopRace({required String raceId, String? userId}) async {
    return _dio.post(
      '/api/race/stop',
      data: {
        'raceId': raceId.trim(),
        if (userId != null && userId.isNotEmpty) 'userId': userId,
      },
    );
  }

  // ==========================================
  // ABONNEMENTS & STRIPE CHECKOUT
  // ==========================================

  /// Récupère la liste et la disponibilité des 3 offres (GET /api/v1/subscriptions/tiers)
  Future<Response> getSubscriptionTiers() async {
    return _dio.get('/api/v1/subscriptions/tiers');
  }

  /// Récupère le statut d'abonnement actuel d'un utilisateur (GET /api/v1/subscriptions/status/:userId)
  Future<Response> getUserSubscriptionStatus(String userId) async {
    return _dio.get('/api/v1/subscriptions/status/${Uri.encodeComponent(userId.trim())}');
  }

  /// Crée une session Stripe Checkout ou active le plan gratuit (POST /api/v1/subscriptions/checkout)
  Future<Response> createSubscriptionCheckout({
    required String userId,
    required String tier,
    String? returnUrl,
    String? cancelUrl,
  }) async {
    return _dio.post(
      '/api/v1/subscriptions/checkout',
      data: {
        'userId': userId.trim(),
        'tier': tier.trim(),
        if (returnUrl != null && returnUrl.isNotEmpty) 'returnUrl': returnUrl,
        if (cancelUrl != null && cancelUrl.isNotEmpty) 'cancelUrl': cancelUrl,
      },
    );
  }

  /// Ouvre le portail client Stripe pour gérer/résilier un abonnement (POST /api/v1/subscriptions/stripe/portal)
  Future<Response> createStripePortalSession({
    required String userId,
    String? returnUrl,
  }) async {
    return _dio.post(
      '/api/v1/subscriptions/stripe/portal',
      data: {
        'userId': userId.trim(),
        if (returnUrl != null && returnUrl.isNotEmpty) 'returnUrl': returnUrl,
      },
    );
  }

  // ===== MODE COACH (CLUB / ÉLITE) =====
  Future<Response> getCoachPlans() async {
    return _dio.get('/api/v1/coach/plans');
  }

  Future<Response> createCoachPlan(Map<String, dynamic> plan) async {
    return _dio.post('/api/v1/coach/plans', data: plan);
  }

  Future<Response> updateCoachPlan(String planId, Map<String, dynamic> plan) async {
    return _dio.put('/api/v1/coach/plans/${Uri.encodeComponent(planId)}', data: plan);
  }

  Future<Response> deleteCoachPlan(String planId) async {
    return _dio.delete('/api/v1/coach/plans/${Uri.encodeComponent(planId)}');
  }

  Future<Response> getGhostPersonalRecord(int distance) async {
    return _dio.get('/api/v1/coach/ghost-pr', queryParameters: {'distance': distance});
  }

  // ===== NOTIFICATIONS PUSH (FCM) =====
  Future<Response> registerPushToken({
    required String token,
    required String platform,
    required String language,
    required bool notificationsEnabled,
  }) async {
    return _dio.post(
      '/api/notifications/tokens',
      data: {
        'token': token.trim(),
        'platform': platform.trim(),
        'language': language.trim(),
        'notificationsEnabled': notificationsEnabled,
      },
    );
  }

  Future<Response> unregisterPushToken({String? token}) async {
    return _dio.delete(
      '/api/notifications/tokens',
      data: {
        if (token != null && token.trim().isNotEmpty) 'token': token.trim(),
      },
    );
  }

  Future<Response> updateUserLanguage(String language) async {
    return _dio.put(
      '/api/user/language',
      data: {'language': language.trim()},
    );
  }

  Future<Response> updateNotificationPreferences({
    bool? notificationsEnabled,
    String? language,
  }) async {
    return _dio.put(
      '/api/notifications/preferences',
      data: {
        if (notificationsEnabled != null)
          'notificationsEnabled': notificationsEnabled,
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim(),
      },
    );
  }

  // ===== INTÉGRATION STRAVA (désactivée côté UI tant que non configurée serveur) =====
  Future<Response> getStravaStatus() async {
    return _dio.get('/api/integrations/strava/status');
  }

  Future<Response> getStravaAuthUrl() async {
    return _dio.get(
      '/api/integrations/strava/auth-url',
      queryParameters: {'platform': 'mobile'},
    );
  }

  Future<Response> updateStravaPreferences({required bool autoSync}) async {
    return _dio.put(
      '/api/integrations/strava/preferences',
      data: {'autoSync': autoSync},
    );
  }

  Future<Response> disconnectStrava() async {
    return _dio.delete('/api/integrations/strava');
  }

  Future<Response> uploadActivityToStrava(String activityId) async {
    return _dio.post(
      '/api/integrations/strava/activities/${Uri.encodeComponent(activityId)}/upload',
    );
  }
}
