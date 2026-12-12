import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../models/rowing_metrics.dart';
import '../services/ble_ftms_service.dart';
import '../services/ble_heart_rate_service.dart';
import '../services/garmin_pairing_service.dart';
import 'ble_scanner_sheet.dart';

enum BleStatusButtonVariant {
  /// Bouton HUD 48×48 dp pour la barre supérieure 3D.
  hud,

  /// Bouton compact >= 44×44 dp pour l'en-tête 2D ou l'AppBar des salons privés.
  compactBar,

  /// Icône >= 44×44 dp pour l'overlay d'accueil Hot Start.
  overlayIcon,
}

enum _BleVisualState {
  connected,
  garminPaired,
  signalLost,
  testMode,
  waiting,
}

/// Bouton Bluetooth persistant affichant en temps réel l'état FTMS + Cardio + Mode Test,
/// et ouvrant la modale d'appairage à chaud sans interrompre la session réseau.
class BleStatusButton extends ConsumerStatefulWidget {
  final BleStatusButtonVariant variant;
  final bool isInActiveSession;
  final double opacity;

  const BleStatusButton({
    super.key,
    this.variant = BleStatusButtonVariant.compactBar,
    this.isInActiveSession = false,
    this.opacity = 1.0,
  });

  @override
  ConsumerState<BleStatusButton> createState() => _BleStatusButtonState();
}

class _BleStatusButtonState extends ConsumerState<BleStatusButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  void _syncPulse(bool shouldBlink) {
    if (shouldBlink) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
        _pulseController.value = 1.0;
      }
    }
  }

  void _openBleModal() {
    HapticFeedback.lightImpact();
    BleScannerSheet.show(
      context,
      requireValidationToEnter: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final bleService = ref.watch(bleFtmsServiceProvider);
    final bleStatus = ref.watch(bleConnectionStatusProvider).valueOrNull ??
        bleService.currentStatus;
    final hrService = ref.watch(bleHeartRateServiceProvider);
    final hrStatus = ref.watch(hrConnectionStatusProvider).valueOrNull ??
        hrService.currentStatus;

    final authState = ref.watch(authControllerProvider);
    final user = authState.valueOrNull;
    final isMember =
        ref.read(authControllerProvider.notifier).isAuthenticatedMember;
    final canUseTestMode = isMember && (user?.canUseVirtualRower ?? false);

    final isTestModeActive = canUseTestMode && bleService.isVirtualRower;
    final isPhysicalConnected =
        bleStatus == BleConnectionStatus.connected && !bleService.isVirtualRower;
    final isGarminPaired = ref.watch(garminPairingProvider).isPaired;
    final isHrConnected = hrStatus == BleConnectionStatus.connected;

    final _BleVisualState visualState;
    if (isTestModeActive) {
      visualState = _BleVisualState.testMode;
    } else if (isPhysicalConnected) {
      visualState = _BleVisualState.connected;
    } else if (isGarminPaired) {
      visualState = _BleVisualState.garminPaired;
    } else if (bleService.hasLostSignal ||
        (widget.isInActiveSession &&
            bleStatus == BleConnectionStatus.disconnected)) {
      visualState = _BleVisualState.signalLost;
    } else {
      visualState = _BleVisualState.waiting;
    }

    _syncPulse(visualState == _BleVisualState.signalLost);

    final Color accentColor;
    final IconData iconData;
    final String tooltip;
    switch (visualState) {
      case _BleVisualState.connected:
        accentColor = AppColors.cyan;
        iconData = Icons.bluetooth_connected_rounded;
        tooltip = i18n.t('ble_status_tooltip_connected');
        break;
      case _BleVisualState.garminPaired:
        accentColor = AppColors.green;
        iconData = Icons.watch_rounded;
        tooltip = i18n.t('garmin_pin_source_summary');
        break;
      case _BleVisualState.signalLost:
        accentColor = AppColors.orange;
        iconData = Icons.bluetooth_disabled_rounded;
        tooltip = i18n.t('ble_status_tooltip_lost');
        break;
      case _BleVisualState.testMode:
        accentColor = const Color(0xFF38BDF8);
        iconData = Icons.science_outlined;
        tooltip = i18n.t('ble_status_tooltip_test');
        break;
      case _BleVisualState.waiting:
        accentColor = const Color(0xFF60A5FA);
        iconData = bleStatus == BleConnectionStatus.scanning
            ? Icons.bluetooth_searching_rounded
            : Icons.bluetooth_rounded;
        tooltip = i18n.t('ble_status_tooltip_waiting');
        break;
    }

    final isHud = widget.variant == BleStatusButtonVariant.hud;
    final isOverlayIcon = widget.variant == BleStatusButtonVariant.overlayIcon;
    final minSize = isHud ? 48.0 : (isOverlayIcon ? 32.0 : 44.0);

    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: widget.opacity,
        child: GestureDetector(
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: _openBleModal,
          child: AnimatedScale(
            scale: _pressed ? 0.92 : 1.0,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOutCubic,
            child: AnimatedBuilder(
              animation: _pulseController,
              builder: (context, _) {
                final blinkFactor = visualState == _BleVisualState.signalLost
                    ? (0.45 + 0.55 * _pulseController.value)
                    : 1.0;

                return ConstrainedBox(
                  constraints: isOverlayIcon
                      ? const BoxConstraints.tightFor(width: 32, height: 32)
                      : BoxConstraints(
                          minWidth: minSize,
                          minHeight: minSize,
                        ),
                  child: Container(
                    padding: isOverlayIcon
                        ? EdgeInsets.zero
                        : EdgeInsets.symmetric(
                            horizontal: isHud ? 12 : 10,
                            vertical: isHud ? 10 : 8,
                          ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: visualState == _BleVisualState.connected
                          ? AppColors.green.withOpacity(0.18)
                          : (visualState == _BleVisualState.signalLost
                              ? accentColor.withOpacity(0.22 * blinkFactor)
                              : (isHud
                                  ? const Color(0xFF060D1D).withOpacity(0.75)
                                  : accentColor.withOpacity(0.14))),
                      borderRadius: BorderRadius.circular(
                        isHud ? 22 : (isOverlayIcon ? 10 : 14),
                      ),
                      border: Border.all(
                        color: visualState == _BleVisualState.signalLost
                            ? accentColor.withOpacity(blinkFactor)
                            : accentColor.withOpacity(
                                visualState == _BleVisualState.connected
                                    ? 0.90
                                    : 0.55,
                              ),
                        width: visualState == _BleVisualState.signalLost
                            ? 1.8
                            : 1.3,
                      ),
                      boxShadow: visualState == _BleVisualState.connected ||
                              visualState == _BleVisualState.signalLost
                          ? [
                              BoxShadow(
                                color: accentColor.withOpacity(0.24 * blinkFactor),
                                blurRadius: 10,
                              ),
                            ]
                          : null,
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        Icon(
                          iconData,
                          color: visualState == _BleVisualState.connected
                              ? AppColors.green
                              : accentColor.withOpacity(
                                  visualState == _BleVisualState.signalLost
                                      ? blinkFactor
                                      : 1.0,
                                ),
                          size: isHud ? 20 : (isOverlayIcon ? 18 : 19),
                        ),
                        if (isHrConnected)
                          Positioned(
                            right: isOverlayIcon ? -3 : -5,
                            top: isOverlayIcon ? -3 : -5,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: const Color(0xFF0A1120),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.pinkAccent,
                                  width: 1.2,
                                ),
                              ),
                              child: const Center(
                                child: Icon(
                                  Icons.favorite,
                                  size: 7.5,
                                  color: Colors.pinkAccent,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
