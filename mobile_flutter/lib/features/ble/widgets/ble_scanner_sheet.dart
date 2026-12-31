import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/orientation_helper.dart';
import '../../auth/controllers/auth_controller.dart';
import '../models/rowing_metrics.dart';
import '../services/ble_ftms_broadcaster_service.dart';
import '../services/ble_ftms_service.dart';
import '../services/ble_heart_rate_service.dart';
import '../services/garmin_pairing_service.dart';
import 'ble_diagnostic_panel.dart';

enum _PrimarySourceTab { ftms, garmin }

/// Écran modal intermédiaire de préparation matériel (Source principale FTMS ou Montre Garmin PIN / Cardio BLE / Mode Test).
/// Structuré en 3 zones fixes (En-tête / Corps scrollable / Pied de modale fixe)
/// avec exclusion mutuelle stricte entre Rameur FTMS et Montre Garmin (PIN).
class BleScannerSheet extends ConsumerStatefulWidget {
  final bool requireValidationToEnter;
  final String? enterButtonLabel;

  const BleScannerSheet({
    super.key,
    this.requireValidationToEnter = false,
    this.enterButtonLabel,
  });

  static Future<bool?> show(
    BuildContext context, {
    bool requireValidationToEnter = false,
    String? enterButtonLabel,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withOpacity(0.65),
      builder: (_) => FlexibleOrientationWrapper(
        child: BleScannerSheet(
          requireValidationToEnter: requireValidationToEnter,
          enterButtonLabel: enterButtonLabel,
        ),
      ),
    );
  }

  @override
  ConsumerState<BleScannerSheet> createState() => _BleScannerSheetState();
}

class _BleScannerSheetState extends ConsumerState<BleScannerSheet> {
  String? _savedDeviceName;
  String? _savedHrDeviceName;
  String? _errorMessage;
  bool _isHrError = false;
  int _selectedPortraitTab = 0; // 0 = Source principale, 1 = Cardio BLE (mode portrait)
  _PrimarySourceTab _selectedSourceTab = _PrimarySourceTab.ftms;
  bool _showBleDiagnostic = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      if (!mounted) return;
      final authNotifier = ref.read(authControllerProvider.notifier);
      final user = ref.read(authControllerProvider).valueOrNull;
      final canUseTestMode =
          authNotifier.isAuthenticatedMember && (user?.canUseVirtualRower ?? false);
      final bleService = ref.read(bleFtmsServiceProvider);
      if (!canUseTestMode && bleService.isVirtualRower) {
        await bleService.disconnect();
      }

      // Exclusion mutuelle au démarrage : si les deux sources sont actives (état hérité login/stockage),
      // on privilégie le rameur BLE physique actif et on déconnecte la montre Garmin (PIN).
      final garminState = ref.read(garminPairingProvider);
      if (bleService.isPhysicalRowerConnected && garminState.isPaired) {
        await ref.read(garminPairingProvider.notifier).disconnectWatch();
      } else if (garminState.isPaired) {
        // Montre Garmin active : s'assurer que le Broadcast FTMS est désactivé.
        if (ref.read(bleFtmsBroadcasterProvider).isEnabled) {
          await ref.read(bleFtmsBroadcasterProvider.notifier).setEnabled(false);
        }
      } else if (garminState.hasActiveCode && mounted) {
        setState(() => _selectedSourceTab = _PrimarySourceTab.garmin);
      }

      final hrService = ref.read(bleHeartRateServiceProvider);
      hrService.attachScanResultsListener();
      final saved = await bleService.getSavedLastDeviceName();
      final savedHr = await hrService.getSavedLastDeviceName();
      if (mounted) {
        setState(() {
          _savedDeviceName = saved;
          _savedHrDeviceName = savedHr;
        });
      }

      // Lancer le scan BLE si aucun matériel principal n'est prêt, ou si le cardio n'est pas connecté
      // (le scan BLE alimente aussi la découverte des ceintures cardio).
      final hrNotConnected =
          hrService.currentStatus != BleConnectionStatus.connected;
      if (!bleService.isHardwareReady(allowTestMode: canUseTestMode) ||
          hrNotConnected) {
        if (!bleService.isPhysicalRowerConnected || hrNotConnected) {
          await bleService.startScan();
          _syncPermissionError(bleService);
        }
      }
    });
  }

  void _syncPermissionError(BleFtmsService bleService) {
    final perm = bleService.lastPermissionResult;
    if (perm.granted) return;
    if (perm.locationServiceRequired) {
      _setError(
        'Activez la localisation (GPS) sur ce téléphone Android pour détecter le rameur Bluetooth.',
      );
    } else if (perm.androidSdkInt >= 31) {
      _setError(
        'Autorisez "Appareils à proximité" (Bluetooth) dans les paramètres Android pour connecter le rameur.',
      );
    } else {
      _setError(
        'Autorisez la localisation dans les paramètres Android pour détecter et connecter le rameur Bluetooth.',
      );
    }
  }

  void _setError(String? message, {bool isHr = false}) {
    if (!mounted) return;
    setState(() {
      _errorMessage = message;
      _isHrError = message != null && isHr;
    });
  }

  Future<void> _connectToScanResult(
    BleFtmsService bleService,
    ScanResult r,
  ) async {
    if (ref.read(garminPairingProvider).isPaired) return;
    _setError(null);
    final displayName = BleFtmsService.resolveScanResultName(
      r,
      languageCode: ref.read(i18nProvider),
    );
    final success = await bleService.connectToDevice(
      r.device,
      knownName: displayName,
      knownRssi: r.rssi,
    );
    if (!mounted) return;
    if (success) {
      setState(() => _savedDeviceName = bleService.deviceName ?? displayName);
    } else {
      if (!bleService.lastPermissionResult.granted) {
        _syncPermissionError(bleService);
      } else {
        final i18n = ref.read(i18nProvider.notifier);
        _setError(i18n.t('ble_err_connect_rower', {'name': displayName}));
        await bleService.startScan();
      }
    }
  }

  Future<void> _reconnectSavedDevice(BleFtmsService bleService) async {
    if (ref.read(garminPairingProvider).isPaired) return;
    _setError(null);
    final success = await bleService.reconnectLastDevice();
    if (!mounted) return;
    if (!success) {
      if (!bleService.lastPermissionResult.granted) {
        _syncPermissionError(bleService);
      } else {
        final i18n = ref.read(i18nProvider.notifier);
        _setError(
          i18n.t('ble_err_reconnect_rower', {
            'name': _savedDeviceName ?? i18n.t('ble_last_rower_fallback'),
          }),
        );
        await bleService.startScan();
      }
    }
  }

  Future<void> _disconnectPhysicalRower(BleFtmsService bleService) async {
    _setError(null);
    if (ref.read(bleFtmsBroadcasterProvider).isEnabled) {
      await ref.read(bleFtmsBroadcasterProvider.notifier).setEnabled(false);
    }
    await bleService.disconnect();
    if (mounted) {
      await bleService.startScan();
    }
  }

  Future<void> _disconnectGarminWatch() async {
    _setError(null);
    await ref.read(garminPairingProvider.notifier).disconnectWatch();
    if (!mounted) return;
    setState(() {
      _selectedSourceTab = _PrimarySourceTab.ftms;
    });
    await ref.read(bleFtmsServiceProvider).startScan();
  }

  Future<void> _connectToHrScanResult(
    BleHeartRateService hrService,
    ScanResult r,
  ) async {
    _setError(null);
    final displayName = BleHeartRateService.resolveScanResultName(
      r,
      languageCode: ref.read(i18nProvider),
    );
    final success =
        await hrService.connectToDevice(r.device, knownName: displayName);
    if (!mounted) return;
    if (success) {
      setState(() => _savedHrDeviceName = displayName);
    } else {
      final i18n = ref.read(i18nProvider.notifier);
      _setError(
        i18n.t('ble_err_connect_hr', {'name': displayName}),
        isHr: true,
      );
      await ref.read(bleFtmsServiceProvider).startScan();
    }
  }

  Future<void> _reconnectSavedHrDevice(BleHeartRateService hrService) async {
    _setError(null);
    final success = await hrService.reconnectLastDevice();
    if (!mounted) return;
    if (!success) {
      final i18n = ref.read(i18nProvider.notifier);
      _setError(
        i18n.t('ble_err_reconnect_hr', {
          'name': _savedHrDeviceName ?? i18n.t('ble_last_hr_fallback'),
        }),
        isHr: true,
      );
      await ref.read(bleFtmsServiceProvider).startScan();
    }
  }

  Future<void> _toggleVirtualRower(BleFtmsService bleService) async {
    final authNotifier = ref.read(authControllerProvider.notifier);
    final user = ref.read(authControllerProvider).valueOrNull;
    final canUseTestMode =
        authNotifier.isAuthenticatedMember && (user?.canUseVirtualRower ?? false);
    if (!canUseTestMode) return;

    _setError(null);
    if (bleService.isVirtualRower) {
      await bleService.disconnect();
      if (mounted) {
        await bleService.startScan();
      }
    } else {
      if (ref.read(bleFtmsBroadcasterProvider).isEnabled) {
        await ref.read(bleFtmsBroadcasterProvider.notifier).setEnabled(false);
      }
      if (ref.read(garminPairingProvider).isPaired) {
        await ref.read(garminPairingProvider.notifier).disconnectWatch();
      }
      await bleService.stopScan();
      await bleService.connectVirtualRower(
        deviceName: ref.read(i18nProvider.notifier).t('ble_device_virtual_test'),
      );
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final authState = ref.watch(authControllerProvider);
    final user = authState.valueOrNull;
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    final canUseTestMode = isMember && (user?.canUseVirtualRower ?? false);
    final bleService = ref.watch(bleFtmsServiceProvider);
    final hrService = ref.watch(bleHeartRateServiceProvider);
    final garminState = ref.watch(garminPairingProvider);
    final hrStatus = ref.watch(hrConnectionStatusProvider).valueOrNull ??
        hrService.currentStatus;
    final hrBpm =
        ref.watch(hrBpmStreamProvider).valueOrNull ?? hrService.currentBpm;

    return StreamBuilder<BleConnectionStatus>(
      stream: bleService.statusStream,
      initialData: bleService.currentStatus,
      builder: (context, statusSnap) {
        final status = statusSnap.data ?? BleConnectionStatus.disconnected;
        final isPhysicalRowerConnected =
            status == BleConnectionStatus.connected && !bleService.isVirtualRower;
        final isTestModeActive = canUseTestMode && bleService.isVirtualRower;
        // Exclusion mutuelle stricte dans le rendu : jamais les deux en même temps.
        final isGarminPaired = garminState.isPaired && !isPhysicalRowerConnected;
        final isReady =
            isPhysicalRowerConnected || isTestModeActive || isGarminPaired;

        // Masquer toute erreur FTMS lorsque la montre Garmin (PIN) est la source active.
        final visibleError =
            (_errorMessage != null && (!isGarminPaired || _isHrError))
                ? _errorMessage
                : null;

        return SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isLandscape = constraints.maxWidth > constraints.maxHeight ||
                  constraints.maxWidth >= 640;

              return Dialog(
                backgroundColor: Colors.transparent,
                insetPadding: EdgeInsets.symmetric(
                  horizontal: isLandscape ? 12 : 12,
                  vertical: isLandscape ? 8 : 14,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      width: constraints.maxWidth,
                      height: isLandscape
                          ? constraints.maxHeight * 0.94
                          : constraints.maxHeight * 0.90,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A1222).withOpacity(0.92),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: isReady
                              ? (isTestModeActive
                                  ? const Color(0xFF10B981).withOpacity(0.75)
                                  : (isGarminPaired
                                      ? AppColors.green.withOpacity(0.75)
                                      : AppColors.cyan.withOpacity(0.75)))
                              : AppColors.cyan.withOpacity(0.35),
                          width: 1.4,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.cyan.withOpacity(0.16),
                            blurRadius: 28,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: isLandscape ? 12 : 14,
                        vertical: isLandscape ? 10 : 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // ZONE 1 : EN-TÊTE FIXE
                          _buildHeader(
                            i18n: i18n,
                            bleService: bleService,
                            status: status,
                            isTestModeActive: isTestModeActive,
                            isPhysicalRowerConnected: isPhysicalRowerConnected,
                            isGarminPaired: isGarminPaired,
                            isLandscape: isLandscape,
                          ),
                          if (visibleError != null) ...[
                            const SizedBox(height: 6),
                            _buildErrorBanner(visibleError),
                          ],
                          const SizedBox(height: 8),

                          // ZONE 2 : CORPS CENTRAL AVEC DÉFILEMENT INDÉPENDANT PAR COLONNE
                          Expanded(
                            child: isLandscape
                                ? _buildLandscapeBody(
                                    i18n: i18n,
                                    bleService: bleService,
                                    status: status,
                                    hrStatus: hrStatus,
                                    hrBpm: hrBpm,
                                    isPhysicalRowerConnected:
                                        isPhysicalRowerConnected,
                                    isGarminPaired: isGarminPaired,
                                    canUseTestMode: canUseTestMode,
                                  )
                                : _buildPortraitBody(
                                    i18n: i18n,
                                    bleService: bleService,
                                    status: status,
                                    hrStatus: hrStatus,
                                    hrBpm: hrBpm,
                                    isPhysicalRowerConnected:
                                        isPhysicalRowerConnected,
                                    isGarminPaired: isGarminPaired,
                                    canUseTestMode: canUseTestMode,
                                  ),
                          ),
                          const SizedBox(height: 8),

                          // ZONE 3 : PIED DE MODALE FIXE (TOUJOURS SÉPARÉ DES CARTES)
                          _buildUnifiedFooter(
                            i18n: i18n,
                            bleService: bleService,
                            isPhysicalRowerConnected: isPhysicalRowerConnected,
                            isGarminPaired: isGarminPaired,
                            isTestModeActive: isTestModeActive,
                            hrStatus: hrStatus,
                            hrBpm: hrBpm,
                            isReady: isReady,
                            canUseTestMode: canUseTestMode,
                            isLandscape: isLandscape,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildHeader({
    required I18nNotifier i18n,
    required BleFtmsService bleService,
    required BleConnectionStatus status,
    required bool isTestModeActive,
    required bool isPhysicalRowerConnected,
    required bool isGarminPaired,
    required bool isLandscape,
  }) {
    final statusBadgeText = isTestModeActive
        ? i18n.t('ble_test_active_badge')
        : (isPhysicalRowerConnected
            ? (bleService.deviceName ?? i18n.t('menu_ble_connected'))
            : (isGarminPaired
                ? i18n.t('garmin_pin_badge_connected')
                : (status == BleConnectionStatus.scanning
                    ? i18n.t('ble_status_scanning')
                    : i18n.t('ble_status_waiting'))));

    final Color badgeColor = isTestModeActive
        ? const Color(0xFF10B981)
        : (isPhysicalRowerConnected
            ? AppColors.cyan
            : (isGarminPaired ? AppColors.green : Colors.amberAccent));

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: AppColors.cyan.withOpacity(0.14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.cyan.withOpacity(0.45)),
          ),
          child: const Icon(
            Icons.bluetooth_searching,
            color: AppColors.cyan,
            size: 18,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  i18n.t('ble_setup_title'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isLandscape ? 16 : 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: badgeColor.withOpacity(0.6)),
                  ),
                  child: Text(
                    statusBadgeText,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: badgeColor,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (status == BleConnectionStatus.scanning)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.cyan,
              ),
            ),
          )
        else
          IconButton(
            tooltip: i18n.t('ble_tooltip_scan'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.refresh_rounded,
                color: AppColors.cyan, size: 20),
            onPressed: () {
              _setError(null);
              bleService.startScan();
            },
          ),
        IconButton(
          tooltip: i18n.t('btn_close'),
          visualDensity: VisualDensity.compact,
          icon:
              const Icon(Icons.close_rounded, color: Colors.white70, size: 22),
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }

  Widget _buildErrorBanner(String message) {
    final perm = ref.read(bleFtmsServiceProvider).lastPermissionResult;
    final showSettingsAction = !perm.granted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.redAccent.withOpacity(0.16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.redAccent.withOpacity(0.55)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ),
          if (showSettingsAction) ...[
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.amberAccent,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                BlePermissionsService.openSettings(
                  locationSettings: perm.locationServiceRequired,
                );
              },
              child: const Text(
                'Paramètres',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Disposition Paysage :
  /// - Standard / Invité : 2 colonnes indépendantes (Source principale | Cardio BLE)
  /// - Testeur : 3 colonnes indépendantes (Source principale | Cardio BLE | Mode Test)
  Widget _buildLandscapeBody({
    required I18nNotifier i18n,
    required BleFtmsService bleService,
    required BleConnectionStatus status,
    required BleConnectionStatus hrStatus,
    required int hrBpm,
    required bool isPhysicalRowerConnected,
    required bool isGarminPaired,
    required bool canUseTestMode,
  }) {
    final primaryHeader = _resolvePrimaryPanelHeader(
      i18n: i18n,
      isPhysicalRowerConnected: isPhysicalRowerConnected,
      isGarminPaired: isGarminPaired,
    );

    if (!canUseTestMode) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _buildPanelCard(
              title: primaryHeader.title,
              icon: primaryHeader.icon,
              accent: primaryHeader.accent,
              child: _buildPrimarySourceSection(
                bleService: bleService,
                status: status,
                isPhysicalRowerConnected: isPhysicalRowerConnected,
                isGarminPaired: isGarminPaired,
                compact: true,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _buildPanelCard(
              title: i18n.t('ble_section_hrm'),
              icon: Icons.favorite_rounded,
              accent: Colors.pinkAccent,
              trailingBadge: hrStatus == BleConnectionStatus.connected && hrBpm > 0
                  ? '$hrBpm BPM'
                  : null,
              child: _buildHeartRateSection(ref, status, compact: true),
            ),
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 10,
          child: _buildPanelCard(
            title: primaryHeader.title,
            icon: primaryHeader.icon,
            accent: primaryHeader.accent,
            compactPadding: true,
            child: _buildPrimarySourceSection(
              bleService: bleService,
              status: status,
              isPhysicalRowerConnected: isPhysicalRowerConnected,
              isGarminPaired: isGarminPaired,
              compact: true,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 9,
          child: _buildPanelCard(
            title: i18n.t('ble_section_hrm'),
            icon: Icons.favorite_rounded,
            accent: Colors.pinkAccent,
            compactPadding: true,
            trailingBadge: hrStatus == BleConnectionStatus.connected && hrBpm > 0
                ? '$hrBpm BPM'
                : null,
            child: _buildHeartRateSection(ref, status, compact: true),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 8,
          child: _buildPanelCard(
            title: i18n.t('ble_section_test'),
            icon: Icons.science_outlined,
            accent: const Color(0xFF10B981),
            compactPadding: true,
            child: SingleChildScrollView(
              child: _buildTestModeCard(i18n, bleService, compact: true),
            ),
          ),
        ),
      ],
    );
  }

  /// Disposition Portrait :
  /// onglets Source principale / Cardio + carte scrollable + (si testeur) carte Mode Test compacte.
  Widget _buildPortraitBody({
    required I18nNotifier i18n,
    required BleFtmsService bleService,
    required BleConnectionStatus status,
    required BleConnectionStatus hrStatus,
    required int hrBpm,
    required bool isPhysicalRowerConnected,
    required bool isGarminPaired,
    required bool canUseTestMode,
  }) {
    final primaryHeader = _resolvePrimaryPanelHeader(
      i18n: i18n,
      isPhysicalRowerConnected: isPhysicalRowerConnected,
      isGarminPaired: isGarminPaired,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPortraitTabSelector(
          ref,
          isGarminPaired: isGarminPaired,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _selectedPortraitTab == 0
              ? _buildPanelCard(
                  title: primaryHeader.title,
                  icon: primaryHeader.icon,
                  accent: primaryHeader.accent,
                  child: _buildPrimarySourceSection(
                    bleService: bleService,
                    status: status,
                    isPhysicalRowerConnected: isPhysicalRowerConnected,
                    isGarminPaired: isGarminPaired,
                    compact: false,
                  ),
                )
              : _buildPanelCard(
                  title: i18n.t('ble_section_hrm'),
                  icon: Icons.favorite_rounded,
                  accent: Colors.pinkAccent,
                  trailingBadge:
                      hrStatus == BleConnectionStatus.connected && hrBpm > 0
                          ? '$hrBpm BPM'
                          : null,
                  child: _buildHeartRateSection(ref, status, compact: false),
                ),
        ),
        if (canUseTestMode) ...[
          const SizedBox(height: 8),
          _buildTestModeCard(i18n, bleService, compact: true),
        ],
      ],
    );
  }

  ({String title, IconData icon, Color accent}) _resolvePrimaryPanelHeader({
    required I18nNotifier i18n,
    required bool isPhysicalRowerConnected,
    required bool isGarminPaired,
  }) {
    if (isGarminPaired) {
      return (
        title: i18n.t('garmin_pin_badge_connected'),
        icon: Icons.watch_rounded,
        accent: AppColors.green,
      );
    }
    if (isPhysicalRowerConnected) {
      return (
        title: i18n.t('ble_section_rower'),
        icon: Icons.rowing_rounded,
        accent: AppColors.cyan,
      );
    }
    return (
      title: i18n.t('ble_section_source_title'),
      icon: _selectedSourceTab == _PrimarySourceTab.garmin
          ? Icons.watch_rounded
          : Icons.rowing_rounded,
      accent: _selectedSourceTab == _PrimarySourceTab.garmin
          ? AppColors.green
          : AppColors.cyan,
    );
  }

  Widget _buildUnifiedFooter({
    required I18nNotifier i18n,
    required BleFtmsService bleService,
    required bool isPhysicalRowerConnected,
    required bool isGarminPaired,
    required bool isTestModeActive,
    required BleConnectionStatus hrStatus,
    required int hrBpm,
    required bool isReady,
    required bool canUseTestMode,
    required bool isLandscape,
  }) {
    final hrConnected = hrStatus == BleConnectionStatus.connected;

    final String primaryStatusText;
    if (isTestModeActive) {
      primaryStatusText = i18n.t('ble_test_ready');
    } else if (isPhysicalRowerConnected) {
      primaryStatusText =
          bleService.deviceName ?? i18n.t('ble_rower_connected_short');
    } else if (isGarminPaired) {
      primaryStatusText = i18n.t('garmin_pin_source_summary');
    } else {
      primaryStatusText = i18n.t('ble_rower_ftms_required');
    }

    final statusSummary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isReady ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 14,
                  color: isReady ? AppColors.green : Colors.white38,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: isLandscape ? 220 : 200,
                    ),
                    child: Text(
                      primaryStatusText,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isReady ? Colors.white : Colors.white70,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  hrConnected ? Icons.favorite : Icons.favorite_border,
                  size: 13,
                  color: hrConnected ? Colors.pinkAccent : Colors.white38,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    hrConnected
                        ? (hrBpm > 0
                            ? i18n.t('ble_hr_bpm_status', {'bpm': hrBpm})
                            : i18n.t('ble_hr_connected_short'))
                        : i18n.t('ble_hr_optional'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                ),
              ],
            ),
          ],
        ),
        if (widget.requireValidationToEnter && !isReady) ...[
          const SizedBox(height: 3),
          Text(
            i18n.t(
              canUseTestMode
                  ? 'ble_validation_required_hint'
                  : 'ble_validation_rower_required_hint',
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.amberAccent, fontSize: 10.5),
          ),
        ],
      ],
    );

    return Container(
      key: const Key('ble_modal_footer'),
      padding: EdgeInsets.symmetric(
        horizontal: isLandscape ? 12 : 10,
        vertical: isLandscape ? 8 : 9,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.32),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
      ),
      child: isLandscape
          ? LayoutBuilder(
              builder: (context, footerConstraints) {
                final double maxButtonWidth =
                    (footerConstraints.maxWidth * 0.46)
                        .clamp(150.0, 260.0)
                        .toDouble();
                final double minButtonWidth =
                    maxButtonWidth < 168.0 ? maxButtonWidth : 168.0;
                return Row(
                  children: [
                    Expanded(child: statusSummary),
                    const SizedBox(width: 12),
                    Flexible(
                      flex: 0,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: minButtonWidth,
                          maxWidth: maxButtonWidth,
                        ),
                        child: _buildPrimaryEnterButton(
                          i18n,
                          isReady,
                          canUseTestMode: canUseTestMode,
                        ),
                      ),
                    ),
                  ],
                );
              },
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                statusSummary,
                const SizedBox(height: 8),
                _buildPrimaryEnterButton(
                  i18n,
                  isReady,
                  canUseTestMode: canUseTestMode,
                ),
              ],
            ),
    );
  }

  Widget _buildPanelCard({
    required String title,
    required IconData icon,
    required Color accent,
    required Widget child,
    String? trailingBadge,
    bool compactPadding = false,
  }) {
    return Container(
      padding: EdgeInsets.all(compactPadding ? 8 : 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              if (trailingBadge != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    trailingBadge,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: accent,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ClipRect(child: child),
          ),
        ],
      ),
    );
  }

  /// Colonne gauche (Source principale) avec 3 états strictement exclusifs :
  /// 1. Connecté à un Rameur FTMS : carte rameur + Broadcast Garmin FTMS + note d'exclusion (aucun bloc Garmin PIN, aucune liste de scan)
  /// 2. Connecté à la Montre Garmin (PIN) : carte montre + Déconnecter la montre + note d'exclusion (aucun bloc FTMS, aucun Broadcast FTMS)
  /// 3. Déconnecté : sélecteur segmenté [Rameur FTMS | Montre Garmin] + flux dédié scrollable.
  Widget _buildPrimarySourceSection({
    required BleFtmsService bleService,
    required BleConnectionStatus status,
    required bool isPhysicalRowerConnected,
    required bool isGarminPaired,
    required bool compact,
  }) {
    final i18n = ref.read(i18nProvider.notifier);

    if (isPhysicalRowerConnected) {
      return SingleChildScrollView(
        key: const Key('primary_source_scroll_ftms_connected'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildConnectedRowerCard(i18n, bleService),
            const SizedBox(height: 8),
            _buildGarminBroadcastCard(ref, compact: compact),
            const SizedBox(height: 8),
            _buildMutualExclusionHint(
              i18n.t('ble_mutual_exclusion_ftms_hint'),
              icon: Icons.info_outline_rounded,
            ),
          ],
        ),
      );
    }

    if (isGarminPaired) {
      return SingleChildScrollView(
        key: const Key('primary_source_scroll_garmin_connected'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildConnectedGarminCard(ref, compact: compact),
            const SizedBox(height: 8),
            _buildMutualExclusionHint(
              i18n.t('ble_mutual_exclusion_garmin_hint'),
              icon: Icons.info_outline_rounded,
            ),
          ],
        ),
      );
    }

    // État Déconnecté : choix exclusif via sélecteur segmenté
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          key: const Key('primary_source_scroll_disconnected'),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSourceSegmentedSelector(i18n),
                const SizedBox(height: 8),
                if (_selectedSourceTab == _PrimarySourceTab.ftms) ...[
                  if (_savedDeviceName != null &&
                      status != BleConnectionStatus.connecting)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: OutlinedButton.icon(
                        icon: const Icon(
                          Icons.history,
                          size: 15,
                          color: AppColors.cyan,
                        ),
                        label: Text(
                          i18n.t(
                            'ble_reconnect_device',
                            {'name': _savedDeviceName},
                          ),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.cyan,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          side: BorderSide(
                            color: AppColors.cyan.withOpacity(0.5),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        onPressed: () => _reconnectSavedDevice(bleService),
                      ),
                    ),
                  _buildRowerScanList(bleService, status),
                ] else ...[
                  _buildGarminPinPairingBody(ref, compact: compact),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSourceSegmentedSelector(I18nNotifier i18n) {
    final isFtms = _selectedSourceTab == _PrimarySourceTab.ftms;
    return Container(
      key: const Key('source_segmented_selector'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.30),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withOpacity(0.10)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSegmentOption(
              key: const Key('source_tab_ftms'),
              label: i18n.t('ble_source_tab_ftms'),
              icon: Icons.rowing_rounded,
              selected: isFtms,
              accent: AppColors.cyan,
              onTap: () {
                if (_selectedSourceTab == _PrimarySourceTab.ftms) return;
                setState(() {
                  _selectedSourceTab = _PrimarySourceTab.ftms;
                  if (!_isHrError) _errorMessage = null;
                });
              },
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _buildSegmentOption(
              key: const Key('source_tab_garmin'),
              label: i18n.t('ble_source_tab_garmin'),
              icon: Icons.watch_rounded,
              selected: !isFtms,
              accent: AppColors.green,
              onTap: () {
                if (_selectedSourceTab == _PrimarySourceTab.garmin) return;
                setState(() {
                  _selectedSourceTab = _PrimarySourceTab.garmin;
                  if (!_isHrError) _errorMessage = null;
                });
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentOption({
    required Key key,
    required String label,
    required IconData icon,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? accent.withOpacity(0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? accent.withOpacity(0.7) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? accent : Colors.white54,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? Colors.white : Colors.white60,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectedRowerCard(
    I18nNotifier i18n,
    BleFtmsService bleService,
  ) {
    return Container(
      key: const Key('connected_ftms_card'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.cyan.withOpacity(0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.cyan.withOpacity(0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle, color: AppColors.cyan, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  i18n.t('menu_ble_connected'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.cyan,
                    fontWeight: FontWeight.w800,
                    fontSize: 11.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                bleService.isSmartRowDirect ? 'SmartRow' : 'FTMS',
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  color: AppColors.cyan,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                key: const Key('toggle_ble_diag_btn'),
                onTap: () => setState(() => _showBleDiagnostic = !_showBleDiagnostic),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _showBleDiagnostic
                        ? AppColors.cyan.withOpacity(0.24)
                        : Colors.white.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: _showBleDiagnostic ? AppColors.cyan : Colors.white24,
                    ),
                  ),
                  child: Text(
                    'Diag',
                    style: TextStyle(
                      color: _showBleDiagnostic ? AppColors.cyan : Colors.white70,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(
                child: Text(
                  bleService.deviceName ?? i18n.t('ble_device_rower_fallback'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ),
              if (bleService.lastConnectedRssi != null) ...[
                const SizedBox(width: 6),
                Text(
                  '${bleService.lastConnectedRssi} dBm',
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
          if (_showBleDiagnostic) const BleDiagnosticPanel(),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 32,
            child: OutlinedButton(
              key: const Key('disconnect_ftms_btn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                side: BorderSide(color: Colors.redAccent.withOpacity(0.45)),
                backgroundColor: Colors.redAccent.withOpacity(0.08),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () => _disconnectPhysicalRower(bleService),
              child: Text(
                i18n.t('ble_disconnect_change'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.redAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectedGarminCard(WidgetRef ref, {required bool compact}) {
    final i18n = ref.read(i18nProvider.notifier);
    final garmin = ref.watch(garminPairingProvider);

    return Container(
      key: const Key('connected_garmin_card'),
      padding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: compact ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: AppColors.green.withOpacity(0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.green.withOpacity(0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.watch_rounded, color: AppColors.green, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      i18n.t('garmin_pin_title'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      i18n.t('garmin_pin_connected_label'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.green,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.green.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.green.withOpacity(0.6)),
                ),
                child: const Text(
                  'PIN',
                  style: TextStyle(
                    color: AppColors.green,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.check_circle, color: AppColors.green, size: 15),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  garmin.deviceId != null && garmin.deviceId!.isNotEmpty
                      ? '${i18n.t('garmin_pin_connected_label')} (${garmin.deviceId})'
                      : i18n.t('garmin_pin_connected_label'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: OutlinedButton.icon(
              key: const Key('disconnect_garmin_btn'),
              icon: const Icon(
                Icons.link_off_rounded,
                size: 14,
                color: Colors.redAccent,
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                side: BorderSide(color: Colors.redAccent.withOpacity(0.45)),
                backgroundColor: Colors.redAccent.withOpacity(0.08),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: _disconnectGarminWatch,
              label: Text(
                i18n.t('garmin_pin_disconnect_btn'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGarminPinPairingBody(WidgetRef ref, {required bool compact}) {
    final i18n = ref.read(i18nProvider.notifier);
    final garmin = ref.watch(garminPairingProvider);
    final notifier = ref.read(garminPairingProvider.notifier);

    return Container(
      key: const Key('garmin_pin_pairing_panel'),
      padding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: compact ? 8 : 10,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: garmin.hasActiveCode
              ? AppColors.cyan.withOpacity(0.7)
              : AppColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.watch_rounded,
                color: garmin.hasActiveCode ? AppColors.cyan : AppColors.green,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      i18n.t('garmin_pin_title'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      garmin.hasActiveCode
                          ? '${i18n.t('garmin_pin_waiting')} (${garmin.formattedCountdown})'
                          : i18n.t('garmin_pin_subtitle'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: garmin.hasActiveCode
                            ? AppColors.cyan
                            : AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (garmin.errorMessage != null) ...[
            Text(
              garmin.errorMessage!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.redAccent, fontSize: 10.5),
            ),
            const SizedBox(height: 6),
          ],
          if (garmin.hasActiveCode) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.35),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.cyan.withOpacity(0.45)),
              ),
              child: Column(
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SelectableText(
                      garmin.pairingCode!,
                      style: AppTheme.pinCodeStyle(
                        fontSize: compact ? 22 : 26,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 6,
                        color: AppColors.cyan,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: AppColors.cyan,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${i18n.t('garmin_pin_waiting')} · ${garmin.formattedCountdown}',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.cyan,
                        side:
                            BorderSide(color: AppColors.cyan.withOpacity(0.5)),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: garmin.isGenerating
                          ? null
                          : () => notifier.generatePairingCode(),
                      child: Text(
                        i18n.t('garmin_pin_regenerate_btn'),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => notifier.cancelPairingCode(),
                      child: Text(
                        i18n.t('garmin_pin_cancel_btn'),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            SizedBox(
              height: 36,
              child: ElevatedButton.icon(
                key: const Key('garmin_pin_generate_btn'),
                icon: garmin.isGenerating
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : const Icon(Icons.pin_outlined, size: 16),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.green,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: garmin.isGenerating
                    ? null
                    : () => notifier.generatePairingCode(),
                label: Text(
                  i18n.t('garmin_pin_generate_btn'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMutualExclusionHint(
    String text, {
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: Colors.white54),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 10.5,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTestModeCard(
    I18nNotifier i18n,
    BleFtmsService bleService, {
    required bool compact,
  }) {
    final isActive = bleService.isVirtualRower;
    return Container(
      padding: EdgeInsets.all(compact ? 9 : 11),
      decoration: BoxDecoration(
        color: isActive
            ? const Color(0xFF10B981).withOpacity(0.18)
            : Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isActive
              ? const Color(0xFF10B981)
              : const Color(0xFF10B981).withOpacity(0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.science_outlined,
                color: Color(0xFF34D399),
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  i18n.t('ble_no_physical_rower'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
              Switch.adaptive(
                value: isActive,
                activeColor: const Color(0xFF10B981),
                onChanged: (_) => _toggleVirtualRower(bleService),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: ElevatedButton.icon(
              icon: Icon(
                isActive ? Icons.check_circle_outline : Icons.play_arrow_rounded,
                size: 16,
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    isActive ? const Color(0xFF059669) : const Color(0xFF10B981),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              onPressed: () => _toggleVirtualRower(bleService),
              label: Text(
                isActive
                    ? i18n.t('ble_test_active_badge')
                    : i18n.t('ble_test_continue_btn'),
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                  height: 1.15,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryEnterButton(
    I18nNotifier i18n,
    bool isReady, {
    required bool canUseTestMode,
  }) {
    final canPress = !widget.requireValidationToEnter || isReady;
    final label = widget.requireValidationToEnter
        ? (widget.enterButtonLabel ?? i18n.t('ble_enter_race_cta'))
        : i18n.t('ble_close_cta');
    final clampedTextScaler = MediaQuery.textScalerOf(context).clamp(
      minScaleFactor: 0.9,
      maxScaleFactor: 1.15,
    );

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: clampedTextScaler),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: ElevatedButton.icon(
          key: const Key('ble_modal_primary_cta'),
          icon: Icon(
            canPress ? Icons.rowing_rounded : Icons.lock_outline_rounded,
            size: 18,
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: canPress ? AppColors.cyan : Colors.white12,
            disabledBackgroundColor: Colors.white10,
            disabledForegroundColor: Colors.white38,
            foregroundColor: Colors.black,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          onPressed: canPress ? () => Navigator.of(context).pop(true) : null,
          label: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPortraitTabSelector(
    WidgetRef ref, {
    required bool isGarminPaired,
  }) {
    final i18n = ref.read(i18nProvider.notifier);
    final hrStatus = ref.watch(hrConnectionStatusProvider).valueOrNull ??
        ref.read(bleHeartRateServiceProvider).currentStatus;
    final hrBpm = ref.watch(hrBpmStreamProvider).valueOrNull ?? 0;
    final hrConnected = hrStatus == BleConnectionStatus.connected;

    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() {
              _selectedPortraitTab = 0;
              _errorMessage = null;
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              decoration: BoxDecoration(
                color: _selectedPortraitTab == 0
                    ? (isGarminPaired ? AppColors.green : AppColors.cyan)
                        .withOpacity(0.16)
                    : AppColors.surfaceLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _selectedPortraitTab == 0
                      ? (isGarminPaired ? AppColors.green : AppColors.cyan)
                      : AppColors.cardBorder,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    isGarminPaired ? Icons.watch_rounded : Icons.rowing,
                    size: 15,
                    color: isGarminPaired ? AppColors.green : AppColors.cyan,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      isGarminPaired
                          ? i18n.t('ble_source_tab_garmin')
                          : i18n.t('ble_tab_rower'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() {
              _selectedPortraitTab = 1;
              _errorMessage = null;
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              decoration: BoxDecoration(
                color: _selectedPortraitTab == 1
                    ? Colors.pinkAccent.withOpacity(0.18)
                    : AppColors.surfaceLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _selectedPortraitTab == 1
                      ? Colors.pinkAccent
                      : (hrConnected
                          ? Colors.pinkAccent.withOpacity(0.5)
                          : AppColors.cardBorder),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.favorite,
                    size: 15,
                    color: Colors.pinkAccent,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      hrConnected && hrBpm > 0
                          ? i18n.t('ble_tab_hr_bpm', {'bpm': hrBpm})
                          : i18n.t('ble_tab_hr'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRowerScanList(
    BleFtmsService bleService,
    BleConnectionStatus status,
  ) {
    final i18n = ref.read(i18nProvider.notifier);
    return StreamBuilder<List<ScanResult>>(
      stream: bleService.scanResultsStream,
      builder: (context, snap) {
        final results = snap.data ?? [];

        if (status == BleConnectionStatus.connecting) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const CircularProgressIndicator(color: AppColors.cyan),
                const SizedBox(height: 10),
                Text(
                  i18n.t('ble_connecting_rower'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          );
        }

        if (results.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 6),
            child: Text(
              status == BleConnectionStatus.scanning
                  ? i18n.t('ble_scanning_rowers')
                  : i18n.t('ble_no_rower_detected'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5),
            ),
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: results.length,
          separatorBuilder: (_, __) =>
              const Divider(color: AppColors.cardBorder, height: 10),
          itemBuilder: (context, index) {
            final r = results[index];
            final name = BleFtmsService.resolveScanResultName(
              r,
              languageCode: ref.read(i18nProvider),
            );
            final isSmartRowPulley =
                BleFtmsService.isSmartRowDirectScanResult(r);
            final isFtmsExr = BleFtmsService.isFtmsOrExrScanResult(r);
            final String modeLabel = isSmartRowPulley
                ? i18n.t('ble_mode_smartrow_direct')
                : (isFtmsExr
                    ? i18n.t('ble_mode_ftms_exr')
                    : i18n.t('ble_mode_rower_ble'));

            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              minLeadingWidth: 0,
              horizontalTitleGap: 8,
              leading: CircleAvatar(
                radius: 15,
                backgroundColor: AppColors.surfaceLight,
                child: Icon(
                  isSmartRowPulley ? Icons.rowing : Icons.fitness_center,
                  color: AppColors.cyan,
                  size: 15,
                ),
              ),
              title: Text(
                name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
              ),
              subtitle: Text(
                '$modeLabel · ${r.rssi} dBm',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 10.5, color: AppColors.textMuted),
              ),
              trailing: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
                onPressed: () => _connectToScanResult(bleService, r),
                child: Text(
                  i18n.t('ble_btn_connect'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHeartRateSection(
    WidgetRef ref,
    BleConnectionStatus scanStatus, {
    required bool compact,
  }) {
    final hrService = ref.watch(bleHeartRateServiceProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final hrStatus = ref.watch(hrConnectionStatusProvider).valueOrNull ??
        hrService.currentStatus;
    final hrBpm =
        ref.watch(hrBpmStreamProvider).valueOrNull ?? hrService.currentBpm;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          key: const Key('heart_rate_scroll'),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hrStatus == BleConnectionStatus.connected)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.pinkAccent.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(10),
                      border:
                          Border.all(color: Colors.pinkAccent.withOpacity(0.6)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.favorite,
                              color: Colors.pinkAccent,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                i18n.t('menu_ble_connected'),
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.pinkAccent,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                hrService.deviceName ??
                                    i18n.t('ble_device_hr_fallback'),
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              hrBpm > 0
                                  ? '$hrBpm BPM'
                                  : i18n.t('ble_hr_waiting_bpm'),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: hrBpm > 0
                                    ? const Color(0xFF34D399)
                                    : Colors.pinkAccent,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          height: 30,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.redAccent,
                              side: BorderSide(
                                color: Colors.redAccent.withOpacity(0.45),
                              ),
                              backgroundColor:
                                  Colors.redAccent.withOpacity(0.08),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: () async {
                              await hrService.disconnect();
                              if (mounted) {
                                await ref
                                    .read(bleFtmsServiceProvider)
                                    .startScan();
                              }
                            },
                            child: Text(
                              i18n.t('ble_disconnect_change'),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (_savedHrDeviceName != null &&
                    hrStatus != BleConnectionStatus.connecting)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton.icon(
                      icon: const Icon(
                        Icons.history,
                        size: 15,
                        color: Colors.pinkAccent,
                      ),
                      label: Text(
                        i18n.t(
                          'ble_reconnect_device',
                          {'name': _savedHrDeviceName},
                        ),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.pinkAccent,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        side: BorderSide(
                          color: Colors.pinkAccent.withOpacity(0.5),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      onPressed: () => _reconnectSavedHrDevice(hrService),
                    ),
                  ),
                StreamBuilder<List<ScanResult>>(
                  stream: hrService.scanResultsStream,
                  builder: (context, snap) {
                    if (hrStatus == BleConnectionStatus.connecting) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const CircularProgressIndicator(
                              color: Colors.pinkAccent,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              i18n.t('ble_connecting_hr'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      );
                    }

                    final results = snap.data ?? [];
                    if (results.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 22,
                          horizontal: 6,
                        ),
                        child: Text(
                          scanStatus == BleConnectionStatus.scanning
                              ? i18n.t('ble_scanning_hr')
                              : i18n.t('ble_no_hr_detected'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      );
                    }

                    return ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: results.length,
                      separatorBuilder: (_, __) =>
                          const Divider(color: AppColors.cardBorder, height: 10),
                      itemBuilder: (context, index) {
                        final r = results[index];
                        final name = BleHeartRateService.resolveScanResultName(
                          r,
                          languageCode: ref.read(i18nProvider),
                        );
                        final hasUuid = r.advertisementData.serviceUuids.any(
                          (u) => u.toString().toLowerCase().contains('180d'),
                        );
                        final subtitle = hasUuid
                            ? i18n.t('ble_hr_subtitle_uuid', {'rssi': r.rssi})
                            : i18n.t('ble_hr_subtitle_watch', {'rssi': r.rssi});

                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          minLeadingWidth: 0,
                          horizontalTitleGap: 8,
                          leading: const CircleAvatar(
                            radius: 15,
                            backgroundColor: AppColors.surfaceLight,
                            child: Icon(
                              Icons.favorite,
                              color: Colors.pinkAccent,
                              size: 15,
                            ),
                          ),
                          title: Text(
                            name,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                          subtitle: Text(
                            subtitle,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                          trailing: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: Colors.pinkAccent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                            ),
                            onPressed: () =>
                                _connectToHrScanResult(hrService, r),
                            child: Text(
                              i18n.t('ble_btn_connect'),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10.5),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildGarminBroadcastCard(WidgetRef ref, {required bool compact}) {
    final i18n = ref.read(i18nProvider.notifier);
    final broadcast = ref.watch(bleFtmsBroadcasterProvider);
    final notifier = ref.read(bleFtmsBroadcasterProvider.notifier);

    final Color accentColor;
    final String statusText;
    if (broadcast.errorMessage != null) {
      accentColor = Colors.redAccent;
      statusText = broadcast.errorMessage!;
    } else if (!broadcast.isEnabled && ref.watch(garminPairingProvider).isPaired) {
      accentColor = AppColors.textMuted;
      statusText = i18n.t('ble_broadcast_off_paired');
    } else if (!broadcast.isEnabled) {
      accentColor = AppColors.textMuted;
      statusText = i18n.t('ble_broadcast_off');
    } else if (broadcast.hasConnectedWatch) {
      accentColor = AppColors.green;
      statusText = i18n.t(
        'ble_broadcast_connected',
        {'count': broadcast.subscribedCount},
      );
    } else {
      accentColor = AppColors.cyan;
      statusText = i18n.t(
        'ble_broadcast_active',
        {'name': BleFtmsBroadcasterService.advertisedDeviceName},
      );
    }

    return Container(
      key: const Key('garmin_broadcast_card'),
      padding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: compact ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: broadcast.isEnabled
              ? accentColor.withOpacity(0.6)
              : AppColors.cardBorder,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.watch,
            color: broadcast.isEnabled ? accentColor : AppColors.textMuted,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  i18n.t('ble_broadcast_title'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  statusText,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: broadcast.errorMessage != null
                        ? Colors.redAccent
                        : (broadcast.hasConnectedWatch
                            ? AppColors.green
                            : AppColors.textMuted),
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            key: const Key('garmin_broadcast_switch'),
            value: broadcast.isEnabled,
            activeColor: AppColors.cyan,
            onChanged: (value) => notifier.setEnabled(value),
          ),
        ],
      ),
    );
  }
}
