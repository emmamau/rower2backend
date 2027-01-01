import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/notifications/notification_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/controllers/auth_controller.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';

class _FakeStorageService extends SecureStorageService {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<String> getOrCreateDeviceId() async => 'flutter_test_device_1';

  @override
  Future<String?> getJwtToken() async => _store['jwt_token'];

  @override
  Future<void> saveJwtToken(String token) async {
    _store['jwt_token'] = token;
  }

  @override
  Future<String?> getDeviceToken() async => _store['device_token'];

  @override
  Future<void> saveDeviceToken(String token) async {
    _store['device_token'] = token;
  }

  @override
  Future<String?> getUserId() async => _store['user_id'];

  @override
  Future<void> saveUserId(String userId) async {
    _store['user_id'] = userId;
  }

  @override
  Future<String?> getDisplayPseudo() async => _store['display_pseudo'];

  @override
  Future<void> saveDisplayPseudo(String pseudo) async {
    _store['display_pseudo'] = pseudo;
  }

  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient(super.storage);

  @override
  Future<Response> registerUser(Map<String, dynamic> payload) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/user/register'),
      statusCode: 201,
      data: {
        'token': 'jwt_new_account_123',
        'user': {
          'id': 'usr_new_1',
          'login': payload['login'] ?? 'NewRower',
          'name': payload['login'] ?? 'NewRower',
          'email': payload['email'] ?? 'new@rowerrace.com',
        },
      },
    );
  }

  @override
  Future<Response> login(String login, String password, {String? deviceId}) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/auth/login'),
      statusCode: 200,
      data: {
        'token': 'jwt_existing_456',
        'user': {
          'id': 'usr_existing_1',
          'login': login,
          'name': login,
          'email': 'existing@rowerrace.com',
        },
      },
    );
  }

  @override
  Future<Response> requestSessionCode({
    required String type,
    String? userId,
    String? roomId,
    String? playerName,
  }) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/session/code'),
      statusCode: 200,
      data: {'code': 'A1B2C'},
    );
  }

  @override
  Future<Response> claimSessionCode({
    required String code,
    required String deviceId,
    String? pseudo,
  }) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/session/claim'),
      statusCode: 200,
      data: {'deviceToken': 'dev_tok_new_account'},
    );
  }
}

class _NoopNotificationService extends NotificationService {
  _NoopNotificationService(super.ref);

  @override
  Future<bool> requestPermissionsIfNeeded() async => true;

  @override
  Future<void> syncTokenWithBackend() async {}
}

void main() {
  group('New account default 3D immersion preferences', () {
    test('AuthController.register enables highlightMyLane3D and enableSpeaker3D by default and persists them',
        () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);

      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          notificationServiceProvider.overrideWith((ref) => _NoopNotificationService(ref)),
        ],
      );
      addTearDown(container.dispose);

      // Attendre l'init initiale
      await container.read(authControllerProvider.notifier).initializationDone;
      await container.read(regattaPreferencesProvider.notifier).ensureLoaded();

      // Options coupées en invité : la création de compte doit les réactiver
      container.read(regattaPreferencesProvider.notifier).setHighlightMyLane3D(false);
      container.read(regattaPreferencesProvider.notifier).setEnableSpeaker3D(false);
      expect(container.read(regattaPreferencesProvider).highlightMyLane3D, isFalse);
      expect(container.read(regattaPreferencesProvider).enableSpeaker3D, isFalse);

      // Création d'un nouveau compte
      await container.read(authControllerProvider.notifier).register({
        'login': 'NewRower',
        'email': 'new@rowerrace.com',
        'password': 'Password123!',
      });

      final afterRegister = container.read(regattaPreferencesProvider);
      expect(afterRegister.highlightMyLane3D, isTrue);
      expect(afterRegister.enableSpeaker3D, isTrue);

      // Rechargement à froid depuis le même stockage -> les deux options restent activées
      final reloaded = RegattaPreferencesNotifier(storage, api);
      await reloaded.ensureLoaded();
      expect(reloaded.state.highlightMyLane3D, isTrue);
      expect(reloaded.state.enableSpeaker3D, isTrue);

      // Une synchronisation backend ultérieure ne doit pas les écraser
      await reloaded.syncFromBackend(const RegattaPreferences());
      expect(reloaded.state.highlightMyLane3D, isTrue);
      expect(reloaded.state.enableSpeaker3D, isTrue);
    });

    test('AuthController.login on an existing account does not force-enable disabled options',
        () async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);

      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          notificationServiceProvider.overrideWith((ref) => _NoopNotificationService(ref)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(authControllerProvider.notifier).initializationDone;
      await container.read(regattaPreferencesProvider.notifier).ensureLoaded();
      container.read(regattaPreferencesProvider.notifier).setHighlightMyLane3D(false);
      container.read(regattaPreferencesProvider.notifier).setEnableSpeaker3D(false);

      await container.read(authControllerProvider.notifier).login('ExistingRower', 'Password123!');

      final afterLogin = container.read(regattaPreferencesProvider);
      expect(afterLogin.highlightMyLane3D, isFalse);
      expect(afterLogin.enableSpeaker3D, isFalse);
    });
  });
}
