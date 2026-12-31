import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/controllers/auth_controller.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_broadcaster_service.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/ble/services/ble_heart_rate_service.dart';
import 'package:rower_race_mobile/features/ble/services/garmin_pairing_service.dart';
import 'package:rower_race_mobile/features/ble/widgets/ble_scanner_sheet.dart';

class _FakeStorage extends SecureStorageService {
  String? savedRowerName;
  String? savedHrName;
  bool broadcastEnabled = false;

  _FakeStorage({this.savedRowerName, this.savedHrName});

  @override
  Future<String?> getLastBleDeviceName() async => savedRowerName;

  @override
  Future<String?> getLastHrBleDeviceName() async => savedHrName;

  @override
  Future<bool> getFtmsBroadcastEnabled() async => broadcastEnabled;

  @override
  Future<void> saveFtmsBroadcastEnabled(bool enabled) async {
    broadcastEnabled = enabled;
  }

  @override
  Future<bool> getGarminWatchPaired() async => false;

  @override
  Future<String?> getGarminWatchDeviceId() async => null;

  @override
  Future<String?> getDeviceToken() async => null;

  @override
  Future<String?> getUserId() async => 'user-test';

  @override
  Future<void> clearGarminWatchPairing() async {}

  @override
  Future<String?> getLanguage() async => 'fr';
}

class _FakeBleFtmsService extends BleFtmsService {
  BleConnectionStatus _fakeStatus;
  final String? _fakeDeviceName;
  final int? _fakeRssi;
  final bool _fakeSmartRow;
  final _fakeStatusCtrl = StreamController<BleConnectionStatus>.broadcast();
  bool disconnectCalled = false;

  _FakeBleFtmsService(
    SecureStorageService storage, {
    BleConnectionStatus initialStatus = BleConnectionStatus.disconnected,
    String? deviceName,
    int? rssi,
    bool isSmartRow = true,
  })  : _fakeStatus = initialStatus,
        _fakeDeviceName = deviceName,
        _fakeRssi = rssi,
        _fakeSmartRow = isSmartRow,
        super(storage);

  @override
  BleConnectionStatus get currentStatus => _fakeStatus;

  @override
  Stream<BleConnectionStatus> get statusStream => _fakeStatusCtrl.stream;

  @override
  String? get deviceName => _fakeDeviceName;

  @override
  int? get lastConnectedRssi => _fakeRssi;

  @override
  bool get isSmartRowDirect => _fakeSmartRow;

  @override
  bool get isPhysicalRowerConnected =>
      _fakeStatus == BleConnectionStatus.connected && !isVirtualRower;

  @override
  Future<void> startScan() async {}

  @override
  Future<void> stopScan() async {}

  @override
  Future<void> disconnect() async {
    disconnectCalled = true;
    _fakeStatus = BleConnectionStatus.disconnected;
    if (!_fakeStatusCtrl.isClosed) {
      _fakeStatusCtrl.add(_fakeStatus);
    }
  }

  @override
  void dispose() {
    _fakeStatusCtrl.close();
    super.dispose();
  }
}

class _FakeBleHeartRateService extends BleHeartRateService {
  _FakeBleHeartRateService(super.storage);

  @override
  void attachScanResultsListener() {}
}

class _FakeBroadcasterService extends BleFtmsBroadcasterService {
  bool lastSetEnabledValue = false;

  _FakeBroadcasterService(
    super.storage,
    super.bleService, {
    bool initialEnabled = false,
  }) {
    state = FtmsBroadcastState(isEnabled: initialEnabled);
  }

  @override
  Future<void> setEnabled(bool enabled, {bool persistPreference = true}) async {
    lastSetEnabledValue = enabled;
    state = state.copyWith(isEnabled: enabled, clearError: true);
  }
}

class _FakeGarminPairingNotifier extends GarminPairingNotifier {
  bool disconnectWatchCalled = false;

  _FakeGarminPairingNotifier(
    ApiClient apiClient,
    RealtimeSocketService socketService,
    SecureStorageService storage,
    Ref ref, {
    required GarminPairingState initialState,
  }) : super(apiClient, socketService, storage, ref) {
    state = initialState;
  }

  @override
  Future<void> initFromStorageAndServer() async {}

  @override
  Future<void> disconnectWatch() async {
    disconnectWatchCalled = true;
    state = const GarminPairingState();
  }
}

class _FakeAuthController extends AuthController {
  _FakeAuthController(
    ApiClient apiClient,
    SecureStorageService storage,
    Ref ref, {
    bool canUseVirtualRower = false,
  }) : super(apiClient, storage, ref) {
    state = AsyncValue.data(
      UserProfile(
        id: 'user-1',
        login: 'user-1',
        name: 'Emma',
        isTester: canUseVirtualRower,
        testModeEnabled: canUseVirtualRower,
      ),
    );
  }

  @override
  Future<void> init() async {}
}

class _FixedFrI18nNotifier extends I18nNotifier {
  _FixedFrI18nNotifier(super.storage) {
    state = 'fr';
  }
}

Future<void> _pumpModal(
  WidgetTester tester, {
  required Size viewportSize,
  required _FakeStorage storage,
  required _FakeBleFtmsService bleService,
  required _FakeBleHeartRateService hrService,
  required _FakeBroadcasterService broadcaster,
  required GarminPairingState garminState,
  double textScaleFactor = 1.0,
  void Function(_FakeGarminPairingNotifier)? onGarminCreated,
}) async {
  tester.view.physicalSize = viewportSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final apiClient = ApiClient(storage);
  final socketService = RealtimeSocketService(storage);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        secureStorageServiceProvider.overrideWithValue(storage),
        apiClientProvider.overrideWithValue(apiClient),
        realtimeSocketServiceProvider.overrideWithValue(socketService),
        i18nProvider.overrideWith((ref) => _FixedFrI18nNotifier(storage)),
        authControllerProvider.overrideWith(
          (ref) => _FakeAuthController(apiClient, storage, ref),
        ),
        bleFtmsServiceProvider.overrideWithValue(bleService),
        bleHeartRateServiceProvider.overrideWithValue(hrService),
        bleFtmsBroadcasterProvider.overrideWith((ref) => broadcaster),
        garminPairingProvider.overrideWith((ref) {
          final notifier = _FakeGarminPairingNotifier(
            apiClient,
            socketService,
            storage,
            ref,
            initialState: garminState,
          );
          onGarminCreated?.call(notifier);
          return notifier;
        }),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScaleFactor),
          ),
          child: child!,
        ),
        home: const Scaffold(
          body: BleScannerSheet(requireValidationToEnter: false),
        ),
      ),
    ),
  );

  await tester.pumpAndSettle();
}

void main() {
  const landscapePhone = Size(844, 390);
  const portraitPhone = Size(390, 844);

  group('BleScannerSheet — 3 états + exclusion mutuelle + zéro chevauchement', () {
    for (final entry in {
      'paysage (844x390)': landscapePhone,
      'portrait (390x844)': portraitPhone,
    }.entries) {
      testWidgets('État 1 Déconnecté en ${entry.key}', (tester) async {
        final storage = _FakeStorage(savedRowerName: 'SmartRow');
        final ble = _FakeBleFtmsService(storage);
        final hr = _FakeBleHeartRateService(storage);
        final broadcaster = _FakeBroadcasterService(storage, ble);

        await _pumpModal(
          tester,
          viewportSize: entry.value,
          storage: storage,
          bleService: ble,
          hrService: hr,
          broadcaster: broadcaster,
          garminState: const GarminPairingState(),
        );

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('source_segmented_selector')), findsOneWidget);
        expect(find.byKey(const Key('source_tab_ftms')), findsOneWidget);
        expect(find.byKey(const Key('source_tab_garmin')), findsOneWidget);
        expect(find.byKey(const Key('garmin_broadcast_card')), findsNothing);
        expect(find.byKey(const Key('connected_garmin_card')), findsNothing);
        expect(find.byKey(const Key('ble_modal_footer')), findsOneWidget);

        // Basculer sur l'onglet Montre Garmin
        await tester.tap(find.byKey(const Key('source_tab_garmin')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('garmin_pin_pairing_panel')), findsOneWidget);
        expect(find.byKey(const Key('garmin_pin_generate_btn')), findsOneWidget);

        // Vérifier que le panneau ne chevauche jamais le pied de modale
        final panelRect =
            tester.getRect(find.byKey(const Key('garmin_pin_pairing_panel')));
        final footerRect =
            tester.getRect(find.byKey(const Key('ble_modal_footer')));
        expect(panelRect.bottom, lessThanOrEqualTo(footerRect.top));
      });

      testWidgets('État 2 Connecté SmartRow / FTMS en ${entry.key}',
          (tester) async {
        final storage = _FakeStorage(savedRowerName: 'SmartRow');
        final ble = _FakeBleFtmsService(
          storage,
          initialStatus: BleConnectionStatus.connected,
          deviceName: 'SmartRow',
          rssi: -71,
        );
        final hr = _FakeBleHeartRateService(storage);
        final broadcaster = _FakeBroadcasterService(storage, ble);

        await _pumpModal(
          tester,
          viewportSize: entry.value,
          storage: storage,
          bleService: ble,
          hrService: hr,
          broadcaster: broadcaster,
          garminState: const GarminPairingState(),
        );

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('connected_ftms_card')), findsOneWidget);
        expect(find.byKey(const Key('garmin_broadcast_card')), findsOneWidget);
        expect(find.byKey(const Key('garmin_broadcast_switch')), findsOneWidget);

        // Exclusion mutuelle : aucun bloc Montre Garmin PIN
        expect(find.byKey(const Key('connected_garmin_card')), findsNothing);
        expect(find.byKey(const Key('garmin_pin_pairing_panel')), findsNothing);
        expect(find.byKey(const Key('disconnect_garmin_btn')), findsNothing);

        // Zéro chevauchement entre Broadcast FTMS et le pied de modale
        final broadcastRect =
            tester.getRect(find.byKey(const Key('garmin_broadcast_card')));
        final footerRect =
            tester.getRect(find.byKey(const Key('ble_modal_footer')));
        expect(broadcastRect.bottom, lessThanOrEqualTo(footerRect.top));

        // Interrupteur Broadcast Garmin FTMS cliquable
        await tester.tap(find.byKey(const Key('garmin_broadcast_switch')));
        await tester.pumpAndSettle();
        expect(broadcaster.lastSetEnabledValue, isTrue);
      });

      testWidgets('État 3 Connecté Montre Garmin (PIN) en ${entry.key}',
          (tester) async {
        final storage = _FakeStorage(savedRowerName: 'SmartRow');
        final ble = _FakeBleFtmsService(storage);
        final hr = _FakeBleHeartRateService(storage);
        final broadcaster = _FakeBroadcasterService(
          storage,
          ble,
          initialEnabled: true,
        );

        await _pumpModal(
          tester,
          viewportSize: entry.value,
          storage: storage,
          bleService: ble,
          hrService: hr,
          broadcaster: broadcaster,
          garminState: const GarminPairingState(
            isPaired: true,
            deviceId: 'e8838174d20fdb10',
            deviceToken: 'tok-garmin',
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('connected_garmin_card')), findsOneWidget);
        expect(find.byKey(const Key('disconnect_garmin_btn')), findsOneWidget);

        // Exclusion mutuelle : aucun bloc FTMS ni Broadcast Garmin FTMS
        expect(find.byKey(const Key('connected_ftms_card')), findsNothing);
        expect(find.byKey(const Key('garmin_broadcast_card')), findsNothing);
        expect(find.byKey(const Key('source_segmented_selector')), findsNothing);
        // Broadcast FTMS automatiquement coupé
        expect(broadcaster.state.isEnabled, isFalse);

        // Zéro chevauchement entre le bouton Déconnecter la montre et le pied de modale
        final disconnectRect =
            tester.getRect(find.byKey(const Key('disconnect_garmin_btn')));
        final footerRect =
            tester.getRect(find.byKey(const Key('ble_modal_footer')));
        expect(disconnectRect.bottom, lessThanOrEqualTo(footerRect.top));
      });
    }

    testWidgets(
        'Double état hérité (SmartRow + Garmin PIN) : privilégie SmartRow et déconnecte la montre',
        (tester) async {
      final storage = _FakeStorage(savedRowerName: 'SmartRow');
      final ble = _FakeBleFtmsService(
        storage,
        initialStatus: BleConnectionStatus.connected,
        deviceName: 'SmartRow',
        rssi: -68,
      );
      final hr = _FakeBleHeartRateService(storage);
      final broadcaster = _FakeBroadcasterService(storage, ble);
      _FakeGarminPairingNotifier? garminNotifier;

      await _pumpModal(
        tester,
        viewportSize: landscapePhone,
        storage: storage,
        bleService: ble,
        hrService: hr,
        broadcaster: broadcaster,
        garminState: const GarminPairingState(
          isPaired: true,
          deviceId: 'e8838174d20fdb10',
          deviceToken: 'tok-garmin',
        ),
        onGarminCreated: (n) => garminNotifier = n,
      );

      expect(tester.takeException(), isNull);
      expect(garminNotifier?.disconnectWatchCalled, isTrue);
      expect(find.byKey(const Key('connected_ftms_card')), findsOneWidget);
      expect(find.byKey(const Key('connected_garmin_card')), findsNothing);
      expect(find.byKey(const Key('garmin_broadcast_card')), findsOneWidget);
    });
  });

  group('Bouton Valider / Fermer — lisibilité, FittedBox et échelle de police', () {
    final viewports = <String, Size>{
      'portrait compact (320x568)': const Size(320, 568),
      'portrait standard (390x844)': const Size(390, 844),
      'paysage compact (640x360)': const Size(640, 360),
      'paysage standard (844x390)': const Size(844, 390),
    };

    for (final vp in viewports.entries) {
      for (final scale in [1.0, 1.3]) {
        testWidgets(
            'Jamais tronqué en ${vp.key} avec textScale=${(scale * 100).round()}%',
            (tester) async {
          final storage = _FakeStorage(savedRowerName: 'SmartRow');
          final ble = _FakeBleFtmsService(
            storage,
            initialStatus: BleConnectionStatus.connected,
            deviceName: 'SmartRow Long Device Name 2026',
            rssi: -65,
          );
          final hr = _FakeBleHeartRateService(storage);
          final broadcaster = _FakeBroadcasterService(storage, ble);

          await _pumpModal(
            tester,
            viewportSize: vp.value,
            textScaleFactor: scale,
            storage: storage,
            bleService: ble,
            hrService: hr,
            broadcaster: broadcaster,
            garminState: const GarminPairingState(),
          );

          expect(tester.takeException(), isNull);

          final ctaFinder = find.byKey(const Key('ble_modal_primary_cta'));
          final footerFinder = find.byKey(const Key('ble_modal_footer'));
          expect(ctaFinder, findsOneWidget);

          // Hauteur confortable >= 44 px et contenu dans le pied de modale
          final ctaRect = tester.getRect(ctaFinder);
          final footerRect = tester.getRect(footerFinder);
          expect(ctaRect.height, greaterThanOrEqualTo(44.0));
          expect(ctaRect.left, greaterThanOrEqualTo(footerRect.left));
          expect(ctaRect.right, lessThanOrEqualTo(footerRect.right));

          // Le libellé est dans un FittedBox(BoxFit.scaleDown) sans troncature
          final labelFinder = find.descendant(
            of: ctaFinder,
            matching: find.text('Valider / Fermer'),
          );
          expect(labelFinder, findsOneWidget);

          final fittedBoxFinder = find.ancestor(
            of: labelFinder,
            matching: find.byType(FittedBox),
          );
          expect(fittedBoxFinder, findsOneWidget);
          final fittedBox = tester.widget<FittedBox>(fittedBoxFinder);
          expect(fittedBox.fit, BoxFit.scaleDown);

          final labelWidget = tester.widget<Text>(labelFinder);
          expect(labelWidget.maxLines, 1);
          expect(labelWidget.softWrap, isFalse);
          expect(labelWidget.overflow, isNot(TextOverflow.ellipsis));

          // Le textScaler appliqué au bouton est borné à <= 1.15
          final btnContext = tester.element(ctaFinder);
          final effectiveScale =
              MediaQuery.textScalerOf(btnContext).scale(10.0) / 10.0;
          expect(effectiveScale, lessThanOrEqualTo(1.15 + 1e-6));
          expect(effectiveScale, greaterThanOrEqualTo(0.9 - 1e-6));
        });
      }
    }
  });
}
