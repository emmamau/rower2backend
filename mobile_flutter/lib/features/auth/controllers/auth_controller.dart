import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../ble/services/ble_ftms_service.dart';
import '../../ble/services/garmin_pairing_service.dart';
import '../../race/models/regatta_preferences.dart';
import '../models/duel_preferences.dart';
import '../models/user_profile.dart';

final authControllerProvider = StateNotifierProvider<AuthController, AsyncValue<UserProfile?>>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final storage = ref.watch(secureStorageServiceProvider);
  return AuthController(apiClient, storage, ref);
});

class AuthController extends StateNotifier<AsyncValue<UserProfile?>> {
  final ApiClient _apiClient;
  final SecureStorageService _storage;
  final Ref _ref;
  final Completer<void> _initCompleter = Completer<void>();
  bool _hasValidJwt = false;

  Future<void> get initializationDone => _initCompleter.future;
  bool get isAuthenticatedMember => _hasValidJwt && state.valueOrNull != null;

  AuthController(this._apiClient, this._storage, this._ref) : super(const AsyncValue.loading()) {
    init();
  }

  /// Initialise la session depuis le stockage persistant chiffré
  Future<void> init() async {
    try {
      final savedUserId = await _storage.getUserId();
      final savedPseudo = await _storage.getDisplayPseudo();
      final jwtToken = await _storage.getJwtToken();
      final devToken = await _storage.getDeviceToken();
      if (!mounted) return;

      if (savedUserId != null && savedUserId.isNotEmpty) {
        if (jwtToken != null && jwtToken.isNotEmpty) {
          // Tenter de rafraîchir le profil utilisateur depuis le serveur
          try {
            final res = await _apiClient.getUserProfile(savedUserId);
            if (!mounted) return;
            if (res.statusCode == 200 && res.data is Map) {
              final profile = UserProfile.fromMap(
                Map<String, dynamic>.from(res.data as Map),
                deviceToken: devToken,
              );
              await _ref
                  .read(regattaPreferencesProvider.notifier)
                  .syncFromBackend(profile.regattaPreferences);
              if (!mounted) return;
              _hasValidJwt = true;
              state = AsyncValue.data(profile);
              unawaited(_ref.read(notificationServiceProvider).syncTokenWithBackend());
              return;
            }
          } catch (_) {}
          if (!mounted) return;
        }

        // Profil hors ligne ou invité avec pseudo persisté
        _hasValidJwt = false;
        state = AsyncValue.data(
          UserProfile(
            id: savedUserId,
            login: savedPseudo ?? savedUserId,
            name: savedPseudo ?? savedUserId,
            deviceToken: devToken,
          ),
        );
      } else {
        _hasValidJwt = false;
        state = const AsyncValue.data(null);
      }
    } catch (e, st) {
      if (!mounted) return;
      _hasValidJwt = false;
      state = AsyncValue.error(e, st);
    } finally {
      if (!_initCompleter.isCompleted) {
        _initCompleter.complete();
      }
    }
  }

  /// Connexion d'un membre avec mot de passe (POST /api/auth/login)
  /// + Auto-provisioning transparent du deviceToken pour /boost si manquant
  Future<UserProfile> login(String login, String password) async {
    state = const AsyncValue.loading();
    try {
      final deviceId = await _storage.getOrCreateDeviceId();
      final res = await _apiClient.login(login, password, deviceId: deviceId);

      if (res.statusCode != 200 || res.data is! Map) {
        throw Exception(res.data?['message'] ?? _ref.read(i18nProvider.notifier).t('auth_err_login'));
      }

      final data = Map<String, dynamic>.from(res.data as Map);
      final token = data['token']?.toString() ?? '';
      await _storage.saveJwtToken(token);

      String? devToken;
      String? pairedDeviceId;
      if (data['pairedDevice'] is Map) {
        devToken = data['pairedDevice']['deviceToken']?.toString();
        pairedDeviceId = data['pairedDevice']['deviceId']?.toString();
      }

      final userMap = data['user'] is Map ? Map<String, dynamic>.from(data['user'] as Map) : data;
      final isGarminPairedOnServer =
          data['isGarminPaired'] == true || userMap['isGarminPaired'] == true;
      final profile = UserProfile.fromMap(userMap, deviceToken: devToken);

      await _storage.saveUserId(profile.id);
      await _storage.saveDisplayPseudo(profile.displayPseudo);

      // Si le compte n'a pas encore de deviceToken (joueur mobile sans montre Garmin),
      // auto-provisionner un deviceToken lié à ce compte membre (jamais en guest_cockpit anonyme)
      if (devToken == null || devToken.isEmpty) {
        devToken = await _autoProvisionDeviceToken(
          profile.displayPseudo,
          deviceId,
          userId: profile.id,
        );
      }

      if (devToken != null && devToken.isNotEmpty) {
        await _storage.saveDeviceToken(devToken);
      }

      final completeProfile = UserProfile.fromMap(userMap, deviceToken: devToken);
      await _ref
          .read(regattaPreferencesProvider.notifier)
          .syncFromBackend(completeProfile.regattaPreferences);
      _hasValidJwt = token.isNotEmpty;
      state = AsyncValue.data(completeProfile);
      unawaited(() async {
        final notif = _ref.read(notificationServiceProvider);
        await notif.requestPermissionsIfNeeded();
        await notif.syncTokenWithBackend();
      }());
      if (isGarminPairedOnServer) {
        await _ref.read(garminPairingProvider.notifier).syncFromAccountLogin(
              isGarminPaired: true,
              deviceToken: devToken,
              deviceId: pairedDeviceId,
            );
      }
      return completeProfile;
    } catch (e) {
      state = const AsyncValue.data(null);
      rethrow;
    }
  }

  /// Résolution atomique du Code Unique 5 Caractères (POST /api/session/claim)
  /// Permet de rejoindre un salon privé ou de lier une session en un geste
  Future<Map<String, dynamic>> claimSessionCode(String code5, {String? customPseudo}) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final res = await _apiClient.claimSessionCode(
      code: code5,
      deviceId: deviceId,
      pseudo: customPseudo,
    );

    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception(res.data?['message'] ?? res.data?['error'] ?? _ref.read(i18nProvider.notifier).t('auth_err_invalid_code'));
    }

    final data = Map<String, dynamic>.from(res.data as Map);
    final devToken = data['deviceToken']?.toString();
    final userId = data['userId']?.toString() ?? 'guest_${code5.toLowerCase()}';
    final playerName = data['playerName']?.toString() ?? customPseudo ?? userId;

    if (devToken != null && devToken.isNotEmpty) {
      await _storage.saveDeviceToken(devToken);
    }
    await _storage.saveUserId(userId);
    await _storage.saveDisplayPseudo(playerName);

    final guestProfile = UserProfile(
      id: userId,
      login: playerName,
      name: playerName,
      deviceToken: devToken,
    );
    state = AsyncValue.data(guestProfile);

    return data;
  }

  /// Assure qu'un joueur invité sans compte dispose d'un deviceToken valide pour /boost
  /// et synchronise son pseudo invité unique (`Invité-XXXX` ou personnalisé).
  Future<String> ensureDeviceToken({String? guestName}) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final trimmedGuest = guestName?.trim();
    final pseudo = (trimmedGuest != null && trimmedGuest.isNotEmpty)
        ? trimmedGuest
        : await _storage.getOrCreateGuestPseudo();
    await _storage.saveGuestPseudo(pseudo);
    await _storage.saveDisplayPseudo(pseudo);

    final existingUserId = (await _storage.getUserId())?.trim();
    final guestUserId = (existingUserId != null && existingUserId.isNotEmpty)
        ? existingUserId
        : 'guest_${deviceId.substring(0, 8)}';

    String? current = await _storage.getDeviceToken();
    if (current != null && current.isNotEmpty) {
      if (!isAuthenticatedMember) {
        await _storage.saveUserId(guestUserId);
        state = AsyncValue.data(
          UserProfile(
            id: guestUserId,
            login: pseudo,
            name: pseudo,
            deviceToken: current,
          ),
        );
      }
      return current;
    }

    final authenticatedUserId = isAuthenticatedMember ? state.valueOrNull?.id : null;
    final newDevToken = await _autoProvisionDeviceToken(
      pseudo,
      deviceId,
      userId: authenticatedUserId,
    );

    if (newDevToken != null && newDevToken.isNotEmpty) {
      await _storage.saveDeviceToken(newDevToken);
      if (!isAuthenticatedMember) {
        await _storage.saveUserId(guestUserId);
        state = AsyncValue.data(
          UserProfile(
            id: guestUserId,
            login: pseudo,
            name: pseudo,
            deviceToken: newDevToken,
          ),
        );
      }
      return newDevToken;
    }

    if (!isAuthenticatedMember) {
      await _storage.saveUserId(guestUserId);
      state = AsyncValue.data(
        UserProfile(
          id: guestUserId,
          login: pseudo,
          name: pseudo,
        ),
      );
    }

    return '';
  }

  /// Auto-provisioning via session/code + session/claim
  Future<String?> _autoProvisionDeviceToken(
    String pseudo,
    String deviceId, {
    String? userId,
  }) async {
    try {
      final cleanUserId = userId?.trim();
      final isMember = cleanUserId != null && cleanUserId.isNotEmpty;
      final codeRes = await _apiClient.requestSessionCode(
        type: isMember ? 'account_link' : 'guest_cockpit',
        userId: isMember ? cleanUserId : null,
        playerName: pseudo,
      );
      if (codeRes.statusCode == 200 && codeRes.data is Map) {
        final code5 = codeRes.data['code']?.toString();
        if (code5 != null && code5.isNotEmpty) {
          final claimRes = await _apiClient.claimSessionCode(
            code: code5,
            deviceId: deviceId,
            pseudo: pseudo,
          );
          if (claimRes.statusCode == 200 && claimRes.data is Map) {
            return claimRes.data['deviceToken']?.toString();
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Inscription d'un nouveau compte client (POST /api/user/register)
  /// Connecte automatiquement l'utilisateur et provisionne un deviceToken pour /boost.
  Future<UserProfile> register(Map<String, dynamic> payload) async {
    try {
      final deviceId = await _storage.getOrCreateDeviceId();
      final res = await _apiClient.registerUser(payload);

      if ((res.statusCode != 200 && res.statusCode != 201) || res.data is! Map) {
        throw Exception(res.data?['message'] ?? _ref.read(i18nProvider.notifier).t('auth_err_register'));
      }

      final data = Map<String, dynamic>.from(res.data as Map);
      final token = data['token']?.toString() ?? '';
      if (token.isNotEmpty) {
        await _storage.saveJwtToken(token);
      }

      final userMap = data['user'] is Map ? Map<String, dynamic>.from(data['user'] as Map) : data;
      final profile = UserProfile.fromMap(userMap);

      await _storage.saveUserId(profile.id);
      await _storage.saveDisplayPseudo(profile.displayPseudo);

      final devToken = await _autoProvisionDeviceToken(
        profile.displayPseudo,
        deviceId,
        userId: profile.id,
      );
      if (devToken != null && devToken.isNotEmpty) {
        await _storage.saveDeviceToken(devToken);
      }

      final completeProfile = UserProfile.fromMap(userMap, deviceToken: devToken);
      final regattaPrefsNotifier = _ref.read(regattaPreferencesProvider.notifier);
      await regattaPrefsNotifier.syncFromBackend(completeProfile.regattaPreferences);
      await regattaPrefsNotifier.applyNewAccountDefaults();
      _hasValidJwt = token.isNotEmpty;
      state = AsyncValue.data(completeProfile);
      unawaited(() async {
        final notif = _ref.read(notificationServiceProvider);
        await notif.requestPermissionsIfNeeded();
        await notif.syncTokenWithBackend();
      }());
      return completeProfile;
    } catch (_) {
      rethrow;
    }
  }

  /// Demande de réinitialisation de mot de passe (POST /api/user/forgot-password)
  Future<String> forgotPassword(String emailOrLogin, {String? language}) async {
    final res = await _apiClient.forgotPassword(emailOrLogin, language: language);
    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception(res.data?['message'] ?? _ref.read(i18nProvider.notifier).t('auth_err_forgot'));
    }
    return res.data['message']?.toString() ?? '';
  }

  /// Réinitialisation du mot de passe avec jeton (POST /api/user/reset-password)
  Future<String> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    final res = await _apiClient.resetPassword(token: token, newPassword: newPassword);
    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception(res.data?['message'] ?? _ref.read(i18nProvider.notifier).t('auth_err_reset'));
    }
    return res.data['message']?.toString() ?? '';
  }

  /// Sauvegarde la personnalisation du kayak sur le serveur (PUT /api/user/kayak)
  Future<KayakCustomization> updateKayakCustomization(KayakCustomization custom) async {
    final current = state.valueOrNull;
    if (current == null) {
      throw Exception(_ref.read(i18nProvider.notifier).t('auth_err_kayak_auth'));
    }
    final res = await _apiClient.updateKayakCustomization(
      userId: current.id,
      kayakCustomization: custom.toMap(),
    );
    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception(res.data?['message'] ?? _ref.read(i18nProvider.notifier).t('auth_err_kayak_update'));
    }
    final data = Map<String, dynamic>.from(res.data as Map);
    final updatedUserMap = data['user'] is Map ? Map<String, dynamic>.from(data['user'] as Map) : null;
    final updatedCustom = updatedUserMap?['kayakCustomization'] is Map
        ? KayakCustomization.fromMap(Map<String, dynamic>.from(updatedUserMap!['kayakCustomization'] as Map))
        : custom;

    state = AsyncValue.data(current.copyWith(kayakCustomization: updatedCustom));
    return updatedCustom;
  }

  /// Rafraîchit le profil utilisateur depuis le serveur
  Future<UserProfile?> refreshProfile() async {
    final current = state.valueOrNull;
    if (current == null) return null;
    try {
      final res = await _apiClient.getUserProfile(current.id);
      if (res.statusCode == 200 && res.data is Map) {
        final refreshed = UserProfile.fromMap(
          Map<String, dynamic>.from(res.data as Map),
          deviceToken: current.deviceToken,
        );
        await _ref
            .read(regattaPreferencesProvider.notifier)
            .syncFromBackend(refreshed.regattaPreferences);
        state = AsyncValue.data(refreshed);
        return refreshed;
      }
    } catch (_) {}
    return current;
  }

  /// Sauvegarde les préférences et disponibilités de duel (PUT /api/duels/preferences)
  Future<DuelPreferences> updateDuelPreferences(DuelPreferences prefs) async {
    final current = state.valueOrNull;
    if (current == null) {
      throw Exception(_ref.read(i18nProvider.notifier).t('auth_err_duel_auth'));
    }
    final res = await _apiClient.updateDuelPreferences(
      userId: current.id,
      duelPreferences: prefs.toMap(),
    );
    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception(res.data?['message'] ?? _ref.read(i18nProvider.notifier).t('auth_err_duel_update'));
    }
    final data = Map<String, dynamic>.from(res.data as Map);
    final updatedPrefs = data['duelPreferences'] is Map
        ? DuelPreferences.fromMap(Map<String, dynamic>.from(data['duelPreferences'] as Map))
        : prefs;
    state = AsyncValue.data(current.copyWith(duelPreferences: updatedPrefs));
    return updatedPrefs;
  }

  /// Déconnexion complète : purge session, tokens, mode test éventuel et retour invité
  Future<void> logout() async {
    _hasValidJwt = false;
    await _ref.read(notificationServiceProvider).unregisterToken();
    final bleService = _ref.read(bleFtmsServiceProvider);
    if (bleService.isVirtualRower) {
      await bleService.disconnect();
    }
    _ref.read(garminPairingProvider.notifier).resetLocalStateOnly();
    await _storage.clearUserSession();
    // S'assure qu'un identifiant invité anonyme propre est prêt dès le retour en mode invité
    await _storage.getOrCreateGuestPseudo();
    state = const AsyncValue.data(null);
  }
}
