import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/controllers/auth_controller.dart';

final garminPairingProvider =
    StateNotifierProvider<GarminPairingNotifier, GarminPairingState>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  final socketService = ref.watch(realtimeSocketServiceProvider);
  final storage = ref.watch(secureStorageServiceProvider);
  return GarminPairingNotifier(apiClient, socketService, storage, ref);
});

class GarminPairingState {
  final bool isPaired;
  final String? pairingCode;
  final int expiresInSeconds;
  final bool isGenerating;
  final String? deviceId;
  final String? deviceToken;
  final String? errorMessage;

  const GarminPairingState({
    this.isPaired = false,
    this.pairingCode,
    this.expiresInSeconds = 0,
    this.isGenerating = false,
    this.deviceId,
    this.deviceToken,
    this.errorMessage,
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
    String? deviceId,
    bool clearDeviceId = false,
    String? deviceToken,
    bool clearDeviceToken = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return GarminPairingState(
      isPaired: isPaired ?? this.isPaired,
      pairingCode: clearPairingCode ? null : (pairingCode ?? this.pairingCode),
      expiresInSeconds: expiresInSeconds ?? this.expiresInSeconds,
      isGenerating: isGenerating ?? this.isGenerating,
      deviceId: clearDeviceId ? null : (deviceId ?? this.deviceId),
      deviceToken:
          clearDeviceToken ? null : (deviceToken ?? this.deviceToken),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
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

  GarminPairingNotifier(
    this._apiClient,
    this._socketService,
    this._storage,
    this._ref,
  ) : super(const GarminPairingState()) {
    _socketSub = _socketService.garminPairedStream.listen(_onSocketGarminPaired);
    initFromStorageAndServer();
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
    state = const GarminPairingState();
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
