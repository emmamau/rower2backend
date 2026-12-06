import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../models/rowing_metrics.dart';
import '../services/ble_ftms_broadcaster_service.dart';
import '../services/ble_ftms_service.dart';
import '../services/ble_heart_rate_service.dart';

class BleScannerSheet extends ConsumerStatefulWidget {
  const BleScannerSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const BleScannerSheet(),
    );
  }

  @override
  ConsumerState<BleScannerSheet> createState() => _BleScannerSheetState();
}

class _BleScannerSheetState extends ConsumerState<BleScannerSheet> {
  String? _savedDeviceName;
  String? _savedHrDeviceName;
  String? _errorMessage;
  int _selectedTab = 0; // 0 = Rameur, 1 = Capteur Cardio BLE

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final bleService = ref.read(bleFtmsServiceProvider);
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
      await bleService.startScan();
    });
  }

  Future<void> _connectToScanResult(BleFtmsService bleService, ScanResult r) async {
    setState(() => _errorMessage = null);
    final displayName = BleFtmsService.resolveScanResultName(r);
    final success = await bleService.connectToDevice(r.device, knownName: displayName);
    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _errorMessage =
            'Échec de connexion à "$displayName". Vérifiez que la poulie SmartRow est réveillée (et déconnectée de l\'app SmartRow en mode direct) ou que le Broadcast EXR est actif.';
      });
      await bleService.startScan();
    }
  }

  Future<void> _reconnectSavedDevice(BleFtmsService bleService) async {
    setState(() => _errorMessage = null);
    final success = await bleService.reconnectLastDevice();
    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _errorMessage =
            'Impossible de joindre "${_savedDeviceName ?? 'le dernier rameur'}". Sélectionnez votre rameur dans la liste ci-dessous.';
      });
      await bleService.startScan();
    }
  }

  Future<void> _connectToHrScanResult(BleHeartRateService hrService, ScanResult r) async {
    setState(() => _errorMessage = null);
    final displayName = BleHeartRateService.resolveScanResultName(r);
    final success = await hrService.connectToDevice(r.device, knownName: displayName);
    if (!mounted) return;
    if (success) {
      setState(() => _savedHrDeviceName = displayName);
    } else {
      setState(() {
        _errorMessage =
            'Échec de connexion cardio à "$displayName". Vérifiez que la ceinture est portée ou que le broadcast cardio de la montre est actif.';
      });
      await ref.read(bleFtmsServiceProvider).startScan();
    }
  }

  Future<void> _reconnectSavedHrDevice(BleHeartRateService hrService) async {
    setState(() => _errorMessage = null);
    final success = await hrService.reconnectLastDevice();
    if (!mounted) return;
    if (!success) {
      setState(() {
        _errorMessage =
            'Impossible de joindre "${_savedHrDeviceName ?? 'le dernier capteur cardio'}". Sélectionnez votre capteur dans la liste ci-dessous.';
      });
      await ref.read(bleFtmsServiceProvider).startScan();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bleService = ref.watch(bleFtmsServiceProvider);
    final statusStream = bleService.statusStream;

    return StreamBuilder<BleConnectionStatus>(
      stream: statusStream,
      initialData: bleService.currentStatus,
      builder: (context, statusSnap) {
        final status = statusSnap.data ?? BleConnectionStatus.disconnected;

        return Container(
          height: MediaQuery.of(context).size.height * 0.75,
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [
              BoxShadow(
                color: Color(0x6600F0FF),
                blurRadius: 20,
                offset: Offset(0, -4),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Poignée de glissement
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.cyan.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      _selectedTab == 0
                          ? 'Connexion Rameur BLE (SmartRow & FTMS)'
                          : 'Capteur Cardio BLE (Ceinture / Montre)',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: _selectedTab == 0 ? AppColors.cyan : Colors.pinkAccent,
                      ),
                    ),
                  ),
                  if (status == BleConnectionStatus.scanning)
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: _selectedTab == 0 ? AppColors.cyan : Colors.pinkAccent,
                      ),
                    )
                  else
                    IconButton(
                      icon: Icon(
                        Icons.refresh,
                        color: _selectedTab == 0 ? AppColors.cyan : Colors.pinkAccent,
                      ),
                      onPressed: () {
                        setState(() => _errorMessage = null);
                        bleService.startScan();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              _buildTabSelector(ref),
              const SizedBox(height: 10),
              if (_selectedTab == 0) ...[
                const Text(
                  'Compatible Poulie WaterRower SmartRow directe, Broadcast EXR, Concept2 PM5, Merach, Domyos...',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
                _buildGarminBroadcastCard(ref),
                const SizedBox(height: 12),
              ] else ...[
                const Text(
                  'Compatible ceintures cardio BLE (Polar, Garmin HRM, Wahoo...) et montres en mode Diffusion Cardio (0x180D).',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
              ],

              // Bouton optionnel de reconnexion rapide 1-tap (ne bloque jamais le scan en cours)
              if (_selectedTab == 0 &&
                  _savedDeviceName != null &&
                  status != BleConnectionStatus.connecting &&
                  status != BleConnectionStatus.connected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.history, size: 16, color: AppColors.cyan),
                      label: Text(
                        'Reconnecter $_savedDeviceName',
                        style: const TextStyle(fontSize: 12, color: AppColors.cyan),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: AppColors.cyan.withOpacity(0.5)),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      onPressed: () => _reconnectSavedDevice(bleService),
                    ),
                  ),
                ),

              if (_selectedTab == 0 &&
                  ref.watch(authControllerProvider).valueOrNull?.canUseVirtualRower == true)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: bleService.isVirtualRower
                          ? const Color(0xFF10B981)
                          : const Color(0xFF10B981).withOpacity(0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.science_outlined, color: Color(0xFF34D399), size: 22),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Rameur virtuel (Mode Test)',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Simuler les coups de rame à l’écran sans rameur Bluetooth.',
                              style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: bleService.isVirtualRower
                              ? Colors.redAccent
                              : const Color(0xFF10B981),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        onPressed: () async {
                          if (bleService.isVirtualRower) {
                            await bleService.disconnect();
                          } else {
                            await bleService.stopScan();
                            await bleService.connectVirtualRower();
                            if (mounted) Navigator.of(context).pop();
                          }
                        },
                        child: Text(
                          bleService.isVirtualRower ? 'Désactiver' : 'Activer',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),

              if (_errorMessage != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: Colors.white, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ),

              Expanded(
                child: _selectedTab == 0
                    ? _buildRowerScanList(bleService, status)
                    : _buildHeartRateSection(ref, status),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTabSelector(WidgetRef ref) {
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
              _selectedTab = 0;
              _errorMessage = null;
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              decoration: BoxDecoration(
                color: _selectedTab == 0
                    ? AppColors.cyan.withOpacity(0.16)
                    : AppColors.surfaceLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _selectedTab == 0 ? AppColors.cyan : AppColors.cardBorder,
                ),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.rowing, size: 16, color: AppColors.cyan),
                  SizedBox(width: 6),
                  Text(
                    'Rameur',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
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
              _selectedTab = 1;
              _errorMessage = null;
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              decoration: BoxDecoration(
                color: _selectedTab == 1
                    ? Colors.pinkAccent.withOpacity(0.18)
                    : AppColors.surfaceLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _selectedTab == 1
                      ? Colors.pinkAccent
                      : (hrConnected ? Colors.pinkAccent.withOpacity(0.5) : AppColors.cardBorder),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.favorite, size: 16, color: Colors.pinkAccent),
                  const SizedBox(width: 6),
                  Text(
                    hrConnected && hrBpm > 0 ? 'Cardio · $hrBpm' : 'Cardio ❤️',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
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

  Widget _buildRowerScanList(BleFtmsService bleService, BleConnectionStatus status) {
    return StreamBuilder<List<ScanResult>>(
      stream: bleService.scanResultsStream,
      builder: (context, snap) {
        final results = snap.data ?? [];

        if (status == BleConnectionStatus.connecting) {
          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(color: AppColors.cyan),
                SizedBox(height: 16),
                Text('Connexion et initialisation SmartRow / FTMS en cours...'),
              ],
            ),
          );
        }

        if (results.isEmpty) {
          return Center(
            child: Text(
              status == BleConnectionStatus.scanning
                  ? 'Recherche de la poulie WaterRower / rameur Bluetooth...'
                  : 'Aucun rameur détecté à proximité.\nDonnez un coup de rame pour réveiller la poulie.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMuted),
            ),
          );
        }

        return ListView.separated(
          itemCount: results.length,
          separatorBuilder: (_, __) => const Divider(color: AppColors.cardBorder),
          itemBuilder: (context, index) {
            final r = results[index];
            final name = BleFtmsService.resolveScanResultName(r);
            final isSmartRowPulley = BleFtmsService.isSmartRowDirectScanResult(r);
            final isFtmsExr = BleFtmsService.isFtmsOrExrScanResult(r);
            final String modeLabel = isSmartRowPulley
                ? 'Poulie SmartRow Directe'
                : (isFtmsExr ? 'FTMS / Broadcast EXR' : 'Rameur BLE');

            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppColors.surfaceLight,
                child: Icon(
                  isSmartRowPulley ? Icons.rowing : Icons.fitness_center,
                  color: AppColors.cyan,
                ),
              ),
              title: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '$modeLabel · Signal: ${r.rssi} dBm',
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
              trailing: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                ),
                onPressed: () => _connectToScanResult(bleService, r),
                child: const Text('Connecter', style: TextStyle(fontSize: 12)),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHeartRateSection(WidgetRef ref, BleConnectionStatus scanStatus) {
    final hrService = ref.watch(bleHeartRateServiceProvider);
    final hrStatus = ref.watch(hrConnectionStatusProvider).valueOrNull ?? hrService.currentStatus;
    final hrBpm = ref.watch(hrBpmStreamProvider).valueOrNull ?? hrService.currentBpm;

    return Column(
      children: [
        if (hrStatus == BleConnectionStatus.connected)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.pinkAccent.withOpacity(0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.pinkAccent.withOpacity(0.6)),
            ),
            child: Row(
              children: [
                const Icon(Icons.favorite, color: Colors.pinkAccent, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hrService.deviceName ?? 'Capteur Cardio BLE',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        hrBpm > 0 ? '$hrBpm BPM en direct' : 'Connecté · En attente du signal BPM...',
                        style: const TextStyle(color: Colors.pinkAccent, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => hrService.disconnect(),
                  child: const Text(
                    'Déconnecter',
                    style: TextStyle(color: Colors.redAccent, fontSize: 12),
                  ),
                ),
              ],
            ),
          )
        else if (_savedHrDeviceName != null && hrStatus != BleConnectionStatus.connecting)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.history, size: 16, color: Colors.pinkAccent),
                label: Text(
                  'Reconnecter $_savedHrDeviceName',
                  style: const TextStyle(fontSize: 12, color: Colors.pinkAccent),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.pinkAccent.withOpacity(0.5)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () => _reconnectSavedHrDevice(hrService),
              ),
            ),
          ),
        Expanded(
          child: StreamBuilder<List<ScanResult>>(
            stream: hrService.scanResultsStream,
            builder: (context, snap) {
              if (hrStatus == BleConnectionStatus.connecting) {
                return const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(color: Colors.pinkAccent),
                      SizedBox(height: 16),
                      Text('Connexion au capteur cardio BLE (0x180D)...'),
                    ],
                  ),
                );
              }

              final results = snap.data ?? [];
              if (results.isEmpty) {
                return Center(
                  child: Text(
                    scanStatus == BleConnectionStatus.scanning
                        ? 'Recherche de ceintures cardio ou montres en broadcast BLE...'
                        : 'Aucun capteur cardio détecté.\nPortez la ceinture ou activez la diffusion FC sur votre montre.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                );
              }

              return ListView.separated(
                itemCount: results.length,
                separatorBuilder: (_, __) => const Divider(color: AppColors.cardBorder),
                itemBuilder: (context, index) {
                  final r = results[index];
                  final name = BleHeartRateService.resolveScanResultName(r);
                  final hasUuid = r.advertisementData.serviceUuids
                      .any((u) => u.toString().toLowerCase().contains('180d'));
                  final subtitle = hasUuid
                      ? 'Service Cardio BLE (0x180D) · ${r.rssi} dBm'
                      : 'Capteur / Montre · ${r.rssi} dBm';

                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      backgroundColor: AppColors.surfaceLight,
                      child: Icon(Icons.favorite, color: Colors.pinkAccent),
                    ),
                    title: Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      subtitle,
                      style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                    ),
                    trailing: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.pinkAccent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      ),
                      onPressed: () => _connectToHrScanResult(hrService, r),
                      child: const Text('Connecter', style: TextStyle(fontSize: 12)),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildGarminBroadcastCard(WidgetRef ref) {
    final broadcast = ref.watch(bleFtmsBroadcasterProvider);
    final notifier = ref.read(bleFtmsBroadcasterProvider.notifier);

    final Color accentColor;
    final String statusText;
    if (broadcast.errorMessage != null) {
      accentColor = Colors.redAccent;
      statusText = broadcast.errorMessage!;
    } else if (!broadcast.isEnabled) {
      accentColor = AppColors.textMuted;
      statusText = 'Rediffuse les trames FTMS (0x2AD1) vers votre montre Garmin (rower.iq)';
    } else if (broadcast.hasConnectedWatch) {
      accentColor = AppColors.green;
      statusText =
          'Montre Garmin connectée (${broadcast.subscribedCount}) · Diffusion en cours';
    } else {
      accentColor = AppColors.cyan;
      statusText =
          'Actif (${BleFtmsBroadcasterService.advertisedDeviceName}) · En attente de montre Garmin...';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(12),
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
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Broadcast Garmin FTMS',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 11,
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
          Switch(
            value: broadcast.isEnabled,
            activeColor: AppColors.cyan,
            onChanged: (value) => notifier.setEnabled(value),
          ),
        ],
      ),
    );
  }
}
