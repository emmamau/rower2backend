import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/controllers/auth_controller.dart';
import 'ble_ftms_service.dart';

final garminPairingProvider =
    StateNotifierProvider<GarminPairingNotifier, GarminPairingState>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final socketService = ref.watch(realtimeSocketServiceProvider);
  final storage = ref.watch(secureStorageServiceProvider);
  return GarminPairingNotifier(apiClient, socketService, storage, ref);
});

class GarminPinPushResult {
  final bool success;
  final String? errorCode;
  final String? message;
  final String? pin;

  const GarminPinPushResult({
    required this.success,
    this.errorCode,
    this.message,
    this.pin,
  });
}

class GarminPairingState {
  final bool isPaired;
  final String? pairingCode;
  final int expiresInSeconds;
  final bool isGenerating;
  final bool isPushingPin;
  final String? deviceId;
  final String? deviceToken;
  final String? errorMessage;
  final String? lastPinPushError;

  const GarminPairingState({
    this.isPaired = false,
    this.pairingCode,
    this.expiresInSeconds = 0,
    this.isGenerating = false,
    this.isPushingPin = false,
    this.deviceId,
    this.deviceToken,
    this.errorMessage,
    this.lastPinPushError,
  });

  bool get hasActiveCode => pairingCode != null && pairingCode!.isNotEmpty;

  String get formattedCountdown {
    final secs = expiresInSeconds < 0 ? 0 : expiresInSeconds;
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  GarminPairingState copyWith({
    bool? isPaired,
    String? pairingCode,
    bool clearPairingCode = false,
    int? expiresInSeconds,
    bool? isGenerating,
    bool? isPushingPin,
    String? deviceId,
    bool clearDeviceId = false,
    String? deviceToken,
    bool clearDeviceToken = false,
    String? errorMessage,
    bool clearError = false,
    String? lastPinPushError,
    bool clearLastPinPushError = false,
  }) {
    return GarminPairingState(
      isPaired: isPaired ?? this.isPaired,
      pairingCode: clearPairingCode ? null : (pairingCode ?? this.pairingCode),
      expiresInSeconds: expiresInSeconds ?? this.expiresInSeconds,
      isGenerating: isGenerating ?? this.isGenerating,
      isPushingPin: isPushingPin ?? this.isPushingPin,
      deviceId: clearDeviceId ? null : (deviceId ?? this.deviceId),
      deviceToken:
          clearDeviceToken ? null : (deviceToken ?? this.deviceToken),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastPinPushError: clearLastPinPushError
          ? null
          : (lastPinPushError ?? this.lastPinPushError),
    );
  }
}

/// Gère le cycle d'appairage par code PIN avec l'application Garmin Connect IQ
/// (aligné sur le protocole POST /api/session/code + garmin:paired + GET /api/garmin/pairing-status).
class GarminPairingNotifier extends StateNotifier<GarminPairingState> {
  final ApiClient _apiClient;
  final RealtimeSocketService _socketService;
  final SecureStorageService _storage;
  final Ref _ref;

  Timer? _countdownTimer;
  Timer? _pollingTimer;
  StreamSubscription<Map<String, dynamic>>? _socketSub;
  String? _pendingUserId;
  Future<void>? _initFuture;
  String? _lastSuccessfulPinPushKey;
  String? _inFlightPinPushKey;

  GarminPairingNotifier(
    this._apiClient,
    this._socketService,
    this._storage,
    this._ref,
  ) : super(const GarminPairingState()) {
    _socketSub = _socketService.garminPairedStream.listen(_onSocketGarminPaired);
    _initFuture = initFromStorageAndServer();
  }

  Future<void> ensureInitialized() async {
    try {
      await (_initFuture ?? Future.value());
    } catch (_) {}
  }

  Future<void> initFromStorageAndServer() async {
    try {
      final savedPaired = await _storage.getGarminWatchPaired();
      final savedDeviceId = await _storage.getGarminWatchDeviceId();
      final savedToken = await _storage.getDeviceToken();
      final savedUserId = await _storage.getUserId();

      if (savedPaired && savedToken != null && savedToken.isNotEmpty) {
        if (mounted) {
          state = state.copyWith(
            isPaired: true,
            deviceId: savedDeviceId,
            deviceToken: savedToken,
          );
        }
        // Vérification silencieuse côté serveur
        try {
          final res = await _apiClient.getGarminPairingStatus(
            userId: savedUserId,
            deviceToken: savedToken,
          );
          if (res.statusCode == 200 && res.data is Map) {
            final data = Map<String, dynamic>.from(res.data as Map);
            final serverPaired =
                data['paired'] == true || data['status'] == 'paired';
            if (serverPaired && mounted) {
              final devId = data['deviceId']?.toString() ?? savedDeviceId;
              if (devId != null && devId.isNotEmpty) {
                await _storage.saveGarminWatchDeviceId(devId);
              }
              state = state.copyWith(
                isPaired: true,
                deviceId: devId,
                deviceToken: data['deviceToken']?.toString() ?? savedToken,
              );
            }
          }
        } catch (_) {
          // Conserver l'état local en cas d'erreur réseau transitoire
        }
      }
    } catch (_) {}
  }

  Future<void> syncFromAccountLogin({
    required bool isGarminPaired,
    String? deviceToken,
    String? deviceId,
  }) async {
    if (!isGarminPaired) return;
    clearPinPushCache();
    await _storage.saveGarminWatchPaired(true);
    if (deviceId != null && deviceId.isNotEmpty) {
      await _storage.saveGarminWatchDeviceId(deviceId);
    }
    if (deviceToken != null && deviceToken.isNotEmpty) {
      await _storage.saveDeviceToken(deviceToken);
    }
    if (mounted) {
      state = state.copyWith(
        isPaired: true,
        deviceId: deviceId ?? state.deviceId,
        deviceToken: deviceToken ?? state.deviceToken,
        clearPairingCode: true,
        clearError: true,
      );
    }
  }

  Future<void> generatePairingCode() async {
    if (state.isGenerating) return;
    try {
      final bleService = _ref.read(bleFtmsServiceProvider);
      if (bleService.isPhysicalRowerConnected) {
        state = state.copyWith(
          errorMessage: _ref
              .read(i18nProvider.notifier)
              .t('garmin_pin_err_rower_connected'),
        );
        return;
      }
    } catch (_) {}
    _stopTimers();
    state = state.copyWith(
      isGenerating: true,
      clearError: true,
      clearPairingCode: true,
    );

    try {
      final user = _ref.read(authControllerProvider).valueOrNull;
      final savedUserId = await _storage.getUserId();
      final deviceId = await _storage.getOrCreateDeviceId();
      final targetUserId = (user?.id.isNotEmpty == true)
          ? user!.id
          : ((savedUserId != null && savedUserId.isNotEmpty)
              ? savedUserId
              : 'guest_${deviceId.substring(0, 8)}');
      final targetPlayerName = (user?.displayPseudo.isNotEmpty == true)
          ? user!.displayPseudo
          : await _storage.getOrCreateGuestPseudo();

      _pendingUserId = targetUserId;
      await _socketService.connect(userId: targetUserId);

      final res = await _apiClient.requestSessionCode(
        type: 'account_link',
        userId: targetUserId,
        playerName: targetPlayerName,
      );

      if (!mounted) return;

      if (res.statusCode == 200 && res.data is Map) {
        final data = Map<String, dynamic>.from(res.data as Map);
        final code = data['code']?.toString().trim().toUpperCase() ?? '';
        final ttl = data['expiresInSeconds'] is num
            ? (data['expiresInSeconds'] as num).toInt()
            : 600;
        if (code.isNotEmpty) {
          state = state.copyWith(
            isGenerating: false,
            pairingCode: code,
            expiresInSeconds: ttl,
            clearError: true,
          );
          _startCountdown();
          _startStatusPolling(code);
          return;
        }
      }

      state = state.copyWith(
        isGenerating: false,
        errorMessage: _ref.read(i18nProvider.notifier).t('garmin_pin_err_generate'),
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isGenerating: false,
        errorMessage: _ref.read(i18nProvider.notifier).t('garmin_pin_err_server'),
      );
    }
  }

  void cancelPairingCode() {
    _stopTimers();
    state = state.copyWith(
      clearPairingCode: true,
      expiresInSeconds: 0,
      isGenerating: false,
      clearError: true,
    );
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (state.expiresInSeconds > 1) {
        state = state.copyWith(expiresInSeconds: state.expiresInSeconds - 1);
      } else {
        _stopTimers();
        state = state.copyWith(
          clearPairingCode: true,
          expiresInSeconds: 0,
          errorMessage: _ref.read(i18nProvider.notifier).t('garmin_pin_err_expired'),
        );
      }
    });
  }

  void _startStatusPolling(String code) {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || state.pairingCode != code || state.isPaired) {
        _pollingTimer?.cancel();
        return;
      }
      try {
        final res = await _apiClient.getGarminPairingStatus(pairingCode: code);
        if (!mounted || state.pairingCode != code) return;
        if (res.statusCode == 200 && res.data is Map) {
          final data = Map<String, dynamic>.from(res.data as Map);
          final statusStr = data['status']?.toString();
          final paired = data['paired'] == true || statusStr == 'paired';
          final token = data['deviceToken']?.toString();
          if (paired && token != null && token.isNotEmpty) {
            await _onWatchPairedSuccess(
              deviceToken: token,
              userId: data['userId']?.toString(),
              deviceId: data['deviceId']?.toString(),
            );
          } else if (statusStr == 'expired') {
            _stopTimers();
            state = state.copyWith(
              clearPairingCode: true,
              expiresInSeconds: 0,
              errorMessage: _ref.read(i18nProvider.notifier).t('garmin_pin_err_expired'),
            );
          }
        }
      } catch (_) {}
    });
  }

  void _onSocketGarminPaired(Map<String, dynamic> data) {
    if (!mounted) return;
    final token = data['deviceToken']?.toString();
    if (token == null || token.isEmpty) return;

    final incomingPin =
        (data['code'] ?? data['pinCode'] ?? data['ticketPin'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
    final activePin = (state.pairingCode ?? '').trim().toUpperCase();
    final isPinMatch =
        activePin.isNotEmpty && incomingPin.isNotEmpty && incomingPin == activePin;

    final user = _ref.read(authControllerProvider).valueOrNull;
    final myUserId = (user?.id ?? _pendingUserId ?? '').trim().toLowerCase();
    final incomingUserId = (data['userId'] ?? '').toString().trim().toLowerCase();
    final isUserMatch =
        myUserId.isNotEmpty && incomingUserId.isNotEmpty && myUserId == incomingUserId;

    final mySocketId = _socketService.socketId;
    final incomingSocketId = data['socketId']?.toString();
    final isSocketMatch = mySocketId != null &&
        mySocketId.isNotEmpty &&
        incomingSocketId == mySocketId;

    if (isPinMatch || isUserMatch || isSocketMatch) {
      _onWatchPairedSuccess(
        deviceToken: token,
        userId: data['userId']?.toString(),
        deviceId: data['deviceId']?.toString(),
      );
    }
  }

  Future<void> _onWatchPairedSuccess({
    required String deviceToken,
    String? userId,
    String? deviceId,
  }) async {
    _stopTimers();
    clearPinPushCache();
    // Exclusion mutuelle stricte : si un rameur FTMS / virtuel était connecté, on le déconnecte.
    try {
      final bleService = _ref.read(bleFtmsServiceProvider);
      if (bleService.isPhysicalRowerConnected || bleService.isVirtualRower) {
        await bleService.disconnect();
      }
    } catch (_) {}
    await _storage.saveGarminWatchPaired(true);
    await _storage.saveDeviceToken(deviceToken);
    if (deviceId != null && deviceId.isNotEmpty) {
      await _storage.saveGarminWatchDeviceId(deviceId);
    }
    if (userId != null && userId.isNotEmpty) {
      final authNotifier = _ref.read(authControllerProvider.notifier);
      if (!authNotifier.isAuthenticatedMember) {
        await _storage.saveUserId(userId);
      }
    }
    if (!mounted) return;
    state = state.copyWith(
      isPaired: true,
      deviceToken: deviceToken,
      deviceId: deviceId,
      clearPairingCode: true,
      expiresInSeconds: 0,
      isGenerating: false,
      clearError: true,
    );
  }

  Future<void> disconnectWatch() async {
    _stopTimers();
    clearPinPushCache();
    final tokenToRevoke = state.deviceToken ?? await _storage.getDeviceToken();
    final user = _ref.read(authControllerProvider).valueOrNull;
    final userToRevoke = user?.id ?? await _storage.getUserId();

    if (tokenToRevoke != null && tokenToRevoke.isNotEmpty) {
      try {
        await _apiClient.resetGarminPairing(
          deviceToken: tokenToRevoke,
          userId: userToRevoke,
        );
      } catch (_) {}
    }

    await _storage.clearGarminWatchPairing();
    if (!mounted) return;
    state = const GarminPairingState();
  }

  void resetLocalStateOnly() {
    _stopTimers();
    clearPinPushCache();
    state = const GarminPairingState();
  }

  void clearPinPushCache() {
    _lastSuccessfulPinPushKey = null;
    _inFlightPinPushKey = null;
  }

  /// Envoie (ou force le renvoi) du code PIN d'un salon privé vers la montre Garmin appairée.
  ///
  /// - Attend la fin de l'initialisation stockage/serveur pour éviter les race conditions au démarrage.
  /// - Déduplique uniquement les envois automatiques déjà réussis (`!force`) pour le même salon et le même token.
  /// - En cas d'échec réseau/5xx, réessaie avec backoff exponentiel sans jamais bloquer un futur envoi.
  /// - Quand `force == true` (appui manuel sur l'icône montre), contourne toute déduplication.
  Future<GarminPinPushResult> pushRoomPinToWatch({
    required String roomIdentifier,
    String? userId,
    bool force = false,
    int maxRetries = 2,
  }) async {
    final cleanIdentifier = roomIdentifier.trim();
    if (cleanIdentifier.isEmpty) {
      debugPrint('[GarminPinPush] Aborted: empty roomIdentifier');
      return const GarminPinPushResult(
        success: false,
        errorCode: 'ROOM_IDENTIFIER_REQUIRED',
        message: 'Identifiant du salon manquant.',
      );
    }

    await ensureInitialized();
    if (!mounted) {
      return const GarminPinPushResult(
        success: false,
        errorCode: 'DISPOSED',
      );
    }

    final storedToken = (state.deviceToken != null && state.deviceToken!.isNotEmpty)
        ? state.deviceToken
        : await _storage.getDeviceToken();
    final hasToken = storedToken != null && storedToken.trim().isNotEmpty;
    if (!state.isPaired && !hasToken) {
      debugPrint(
        '[GarminPinPush] Aborted: watch not paired (room=$cleanIdentifier, force=$force)',
      );
      return const GarminPinPushResult(
        success: false,
        errorCode: 'NO_WATCH_PAIRED',
        message: 'Aucune montre Garmin appairée.',
      );
    }

    final authUser = _ref.read(authControllerProvider).valueOrNull;
    final storedUserId = await _storage.getUserId();
    final resolvedUserId = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : ((authUser?.id.isNotEmpty == true)
            ? authUser!.id
            : (storedUserId ?? ''));

    final pushKey = '$cleanIdentifier|${storedToken ?? ''}|$resolvedUserId';
    if (!force && _lastSuccessfulPinPushKey == pushKey) {
      debugPrint(
        '[GarminPinPush] Skipped duplicate auto-push (room=$cleanIdentifier)',
      );
      return const GarminPinPushResult(success: true);
    }
    if (!force && _inFlightPinPushKey == pushKey) {
      debugPrint(
        '[GarminPinPush] Skipped concurrent auto-push already in flight (room=$cleanIdentifier)',
      );
      return const GarminPinPushResult(success: true);
    }

    _inFlightPinPushKey = pushKey;
    state = state.copyWith(isPushingPin: true, clearLastPinPushError: true);
    debugPrint(
      '[GarminPinPush] Dispatch start (room=$cleanIdentifier, force=$force, '
      'isPaired=${state.isPaired}, hasToken=$hasToken, userId=${resolvedUserId.isNotEmpty})',
    );

    final totalAttempts = force ? 2 : (maxRetries + 1);
    GarminPinPushResult lastResult = const GarminPinPushResult(
      success: false,
      errorCode: 'UNKNOWN',
    );

    try {
      for (var attempt = 1; attempt <= totalAttempts; attempt++) {
        try {
          final res = await _apiClient.pushPinToPrivateRoom(
            identifier: cleanIdentifier,
            userId: resolvedUserId.isNotEmpty ? resolvedUserId : null,
            deviceToken: hasToken ? storedToken.trim() : null,
          );
          final data = res.data is Map
              ? Map<String, dynamic>.from(res.data as Map)
              : const <String, dynamic>{};

          if (res.statusCode == 200 && data['success'] != false) {
            _lastSuccessfulPinPushKey = pushKey;
            debugPrint(
              '[GarminPinPush] Success (room=$cleanIdentifier, attempt=$attempt, pin=${data['pin'] ?? ''})',
            );
            if (mounted) {
              state = state.copyWith(
                isPushingPin: false,
                clearLastPinPushError: true,
              );
            }
            return GarminPinPushResult(
              success: true,
              pin: data['pin']?.toString(),
              message: data['message']?.toString(),
            );
          }

          final errCode = data['code']?.toString();
          final errMsg = data['message']?.toString() ?? 'HTTP ${res.statusCode}';
          lastResult = GarminPinPushResult(
            success: false,
            errorCode: errCode ?? 'HTTP_${res.statusCode}',
            message: errMsg,
          );
          debugPrint(
            '[GarminPinPush] Server rejected (room=$cleanIdentifier, attempt=$attempt, '
            'status=${res.statusCode}, code=$errCode, msg=$errMsg)',
          );
          // Ne pas réessayer les erreurs fonctionnelles définitives (4xx)
          if (res.statusCode != null &&
              res.statusCode! >= 400 &&
              res.statusCode! < 500) {
            break;
          }
        } on DioException catch (e) {
          final status = e.response?.statusCode;
          final data = e.response?.data is Map
              ? Map<String, dynamic>.from(e.response!.data as Map)
              : const <String, dynamic>{};
          final errCode = data['code']?.toString() ??
              (status != null ? 'HTTP_$status' : e.type.name);
          final errMsg = data['message']?.toString() ?? e.message ?? 'Network error';
          lastResult = GarminPinPushResult(
            success: false,
            errorCode: errCode,
            message: errMsg,
          );
          debugPrint(
            '[GarminPinPush] DioException (room=$cleanIdentifier, attempt=$attempt/$totalAttempts, '
            'status=$status, code=$errCode, msg=$errMsg)',
          );
          if (status != null && status >= 400 && status < 500) {
            break;
          }
        } catch (e) {
          lastResult = GarminPinPushResult(
            success: false,
            errorCode: 'EXCEPTION',
            message: e.toString(),
          );
          debugPrint(
            '[GarminPinPush] Unexpected error (room=$cleanIdentifier, attempt=$attempt/$totalAttempts): $e',
          );
        }

        if (attempt < totalAttempts && mounted) {
          await Future.delayed(Duration(milliseconds: 600 * attempt));
        }
      }
    } finally {
      if (_inFlightPinPushKey == pushKey) {
        _inFlightPinPushKey = null;
      }
      if (mounted) {
        state = state.copyWith(
          isPushingPin: false,
          lastPinPushError: lastResult.success ? null : lastResult.message,
          clearLastPinPushError: lastResult.success,
        );
      }
    }

    return lastResult;
  }

  void _stopTimers() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  @override
  void dispose() {
    _stopTimers();
    _socketSub?.cancel();
    super.dispose();
  }
}
