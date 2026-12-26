import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../models/ble_ftms_diagnostic.dart';
import '../services/ble_ftms_service.dart';

/// Panneau compact de diagnostic BLE FTMS (0x2AD1 / 0x1236) intégré dans la carte
/// rameur connecté de [BleScannerSheet]. Disponible en Release pour diagnostiquer
/// en direct la réception et le décodage des trames sur un téléphone Android.
class BleDiagnosticPanel extends ConsumerWidget {
  const BleDiagnosticPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final diag = ref.watch(bleDiagnosticStreamProvider).valueOrNull ??
        ref.read(bleFtmsServiceProvider).currentDiagnostic;
    final overlayEnabled = ref.watch(bleDiagnosticOverlayEnabledProvider);

    final mtuText = diag.negotiatedMtu != null ? '${diag.negotiatedMtu}' : 'def';
    final statusColor = diag.hasPacket
        ? AppColors.green
        : (diag.notifyEnabled ? Colors.amberAccent : Colors.redAccent);

    return Container(
      key: const Key('ble_diagnostic_panel'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF060C18).withOpacity(0.92),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: statusColor.withOpacity(0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${diag.protocolLabel} · #${diag.packetCount} · MTU=$mtuText · '
                  '${diag.notifyEnabled ? "Notify OK" : "Notify ?"}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              Text(
                diag.formattedTime,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            diag.hasPacket
                ? 'len=${diag.length}${diag.flagsHex != null ? " flg=${diag.flagsHex}" : ""} | ${diag.rawHex}'
                : 'Aucune trame 0x2AD1 reçue (${diag.lastEvent ?? "en attente"})',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 9.5,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${diag.watts}W · ${diag.distance}${diag.usingSyntheticDistance ? "m*" : "m"} · '
                  '${diag.strokeRate.toStringAsFixed(1)} spm · #${diag.strokeCount} coups',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.cyan,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              InkWell(
                key: const Key('ble_diag_overlay_toggle'),
                onTap: () {
                  ref.read(bleDiagnosticOverlayEnabledProvider.notifier).state =
                      !overlayEnabled;
                },
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: overlayEnabled
                        ? AppColors.cyan.withOpacity(0.22)
                        : Colors.white.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: overlayEnabled
                          ? AppColors.cyan
                          : Colors.white24,
                    ),
                  ),
                  child: Text(
                    overlayEnabled ? 'HUD ON' : 'HUD OFF',
                    style: TextStyle(
                      color: overlayEnabled ? AppColors.cyan : Colors.white70,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mini bandeau de diagnostic BLE superposé sur l'écran de course lorsque activé.
class BleDiagnosticRaceOverlay extends ConsumerWidget {
  const BleDiagnosticRaceOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(bleDiagnosticOverlayEnabledProvider);
    if (!enabled) return const SizedBox.shrink();

    final diag = ref.watch(bleDiagnosticStreamProvider).valueOrNull ??
        ref.read(bleFtmsServiceProvider).currentDiagnostic;
    final statusColor = diag.hasPacket ? AppColors.green : Colors.amberAccent;

    return Material(
      color: Colors.transparent,
      child: Container(
        key: const Key('ble_diagnostic_race_overlay'),
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFF060C18).withOpacity(0.86),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: statusColor.withOpacity(0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'BLE ${diag.protocolLabel} #${diag.packetCount} · ${diag.formattedTime} · '
                    '${diag.watts}W · ${diag.distance}${diag.usingSyntheticDistance ? "m*" : "m"} · '
                    '${diag.strokeRate.toStringAsFixed(1)}spm',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Text(
                    diag.hasPacket
                        ? 'len=${diag.length} ${diag.flagsHex ?? ""} | ${diag.rawHex}'
                        : 'En attente de trames 0x2AD1 (${diag.lastEvent ?? "-"})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 9.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () {
                ref.read(bleDiagnosticOverlayEnabledProvider.notifier).state = false;
              },
              child: const Icon(Icons.close, color: Colors.white60, size: 15),
            ),
          ],
        ),
      ),
    );
  }
}
