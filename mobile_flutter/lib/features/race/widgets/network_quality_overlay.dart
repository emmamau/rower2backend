import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/network_quality_status.dart';
import '../../../core/network/realtime_socket_service.dart';
import '../../../core/theme/app_theme.dart';

/// Pastille compacte d'indicateur de qualité réseau (icône Wi-Fi colorée).
/// Un tap affiche / replie la latence en ms.
class NetworkQualityBadge extends ConsumerStatefulWidget {
  const NetworkQualityBadge({super.key});

  @override
  ConsumerState<NetworkQualityBadge> createState() => _NetworkQualityBadgeState();
}

class _NetworkQualityBadgeState extends ConsumerState<NetworkQualityBadge> {
  bool _showDetails = false;

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final socket = ref.watch(realtimeSocketServiceProvider);

    return StreamBuilder<NetworkQualitySnapshot>(
      stream: socket.networkQualityStream,
      initialData: socket.currentNetworkQuality,
      builder: (context, snap) {
        final q = snap.data ?? const NetworkQualitySnapshot.offline();
        final color = _colorForLevel(q.level);
        final icon = _iconForLevel(q.level);
        final tooltip = _labelForLevel(i18n, q.level);
        final msText = q.latencyMs != null ? '${q.latencyMs} ms' : (q.isConnected ? '-- ms' : i18n.t('net_status_offline_short'));

        return Tooltip(
          message: tooltip,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('network_quality_badge'),
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() => _showDetails = !_showDetails),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: EdgeInsets.symmetric(
                  horizontal: _showDetails ? 9 : 7,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF070F1F).withOpacity(0.76),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: color.withOpacity(0.78),
                    width: 1.25,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withOpacity(q.level.isCritical ? 0.35 : 0.16),
                      blurRadius: q.level.isCritical ? 12 : 6,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: color),
                    if (_showDetails) ...[
                      const SizedBox(width: 6),
                      Text(
                        msText,
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Alerte centrale non bloquante lorsque la connexion devient insuffisante (Rouge ou Déconnecté).
/// Se ferme manuellement ou disparaît automatiquement après 2s stables.
class NetworkQualityAlertBanner extends ConsumerStatefulWidget {
  final bool enabled;

  const NetworkQualityAlertBanner({super.key, this.enabled = true});

  @override
  ConsumerState<NetworkQualityAlertBanner> createState() =>
      _NetworkQualityAlertBannerState();
}

class _NetworkQualityAlertBannerState
    extends ConsumerState<NetworkQualityAlertBanner> {
  StreamSubscription<NetworkQualitySnapshot>? _sub;
  Timer? _recoverTimer;
  NetworkQualitySnapshot _snapshot = const NetworkQualitySnapshot.offline();
  bool _visible = false;
  bool _dismissedForIncident = false;

  @override
  void initState() {
    super.initState();
    final socket = ref.read(realtimeSocketServiceProvider);
    _applySnapshot(socket.currentNetworkQuality, immediate: true);
    _sub = socket.networkQualityStream.listen((q) => _applySnapshot(q));
  }

  void _applySnapshot(NetworkQualitySnapshot q, {bool immediate = false}) {
    if (!mounted) return;
    _snapshot = q;
    if (q.level.isCritical) {
      _recoverTimer?.cancel();
      _recoverTimer = null;
      if (!_dismissedForIncident && !_visible) {
        if (immediate) {
          _visible = true;
        } else {
          setState(() => _visible = true);
        }
      } else if (!immediate) {
        setState(() {});
      }
    } else {
      if (_visible && _recoverTimer == null) {
        _recoverTimer = Timer(const Duration(seconds: 2), () {
          if (!mounted) return;
          setState(() {
            _visible = false;
            _dismissedForIncident = false;
          });
          _recoverTimer = null;
        });
      } else if (!_visible && _dismissedForIncident) {
        _dismissedForIncident = false;
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _recoverTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || !_visible) {
      return const SizedBox.shrink();
    }
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final isOffline = _snapshot.level == NetworkQualityLevel.offline;
    final accent = isOffline ? AppColors.red : const Color(0xFFEF4444);
    final title = isOffline
        ? i18n.t('net_alert_offline_title')
        : i18n.t('net_alert_poor_title');
    final body = isOffline
        ? i18n.t('net_alert_offline_body')
        : i18n.t('net_alert_poor_body', {
            'ms': (_snapshot.latencyMs ?? 0).toString(),
          });

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Material(
          color: Colors.transparent,
          child: Container(
            key: const Key('network_quality_alert'),
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1A0A0E).withOpacity(0.92),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: accent.withOpacity(0.85), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: accent.withOpacity(0.32),
                  blurRadius: 18,
                  spreadRadius: 1,
                ),
                BoxShadow(
                  color: Colors.black.withOpacity(0.55),
                  blurRadius: 14,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isOffline ? Icons.wifi_off_rounded : Icons.wifi_1_bar_rounded,
                  color: accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        body,
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.82),
                          fontSize: 11.5,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Colors.white.withOpacity(0.75),
                  ),
                  onPressed: () {
                    setState(() {
                      _visible = false;
                      _dismissedForIncident = true;
                    });
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color _colorForLevel(NetworkQualityLevel level) {
  switch (level) {
    case NetworkQualityLevel.good:
      return const Color(0xFF10B981);
    case NetworkQualityLevel.degraded:
      return const Color(0xFFF59E0B);
    case NetworkQualityLevel.poor:
    case NetworkQualityLevel.offline:
      return const Color(0xFFEF4444);
  }
}

IconData _iconForLevel(NetworkQualityLevel level) {
  switch (level) {
    case NetworkQualityLevel.good:
      return Icons.wifi_rounded;
    case NetworkQualityLevel.degraded:
      return Icons.wifi_2_bar_rounded;
    case NetworkQualityLevel.poor:
      return Icons.wifi_1_bar_rounded;
    case NetworkQualityLevel.offline:
      return Icons.wifi_off_rounded;
  }
}

String _labelForLevel(I18nNotifier i18n, NetworkQualityLevel level) {
  switch (level) {
    case NetworkQualityLevel.good:
      return i18n.t('net_status_good');
    case NetworkQualityLevel.degraded:
      return i18n.t('net_status_degraded');
    case NetworkQualityLevel.poor:
      return i18n.t('net_status_poor');
    case NetworkQualityLevel.offline:
      return i18n.t('net_status_offline');
  }
}
