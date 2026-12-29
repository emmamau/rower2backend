import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';

class StravaStatus {
  final bool enabled;
  final bool configured;
  final bool connected;
  final String? athleteId;
  final String? athleteName;
  final String? athleteUsername;
  final bool autoSync;
  final String? lastSyncAt;
  final String? lastSyncError;

  const StravaStatus({
    this.enabled = false,
    this.configured = false,
    this.connected = false,
    this.athleteId,
    this.athleteName,
    this.athleteUsername,
    this.autoSync = false,
    this.lastSyncAt,
    this.lastSyncError,
  });

  static const StravaStatus disabled = StravaStatus();

  bool get isVisible => enabled && configured;

  factory StravaStatus.fromMap(Map<String, dynamic> map) {
    return StravaStatus(
      enabled: map['enabled'] == true,
      configured: map['configured'] == true,
      connected: map['connected'] == true,
      athleteId: map['athleteId']?.toString(),
      athleteName: map['athleteName']?.toString(),
      athleteUsername: map['athleteUsername']?.toString(),
      autoSync: map['autoSync'] == true,
      lastSyncAt: map['lastSyncAt']?.toString(),
      lastSyncError: map['lastSyncError']?.toString(),
    );
  }
}

final stravaStatusProvider =
    StateNotifierProvider<StravaStatusNotifier, StravaStatus>((ref) {
  return StravaStatusNotifier(ref);
});

class StravaStatusNotifier extends StateNotifier<StravaStatus> {
  final Ref _ref;

  StravaStatusNotifier(this._ref) : super(StravaStatus.disabled);

  Future<void> refresh() async {
    try {
      final res = await _ref.read(apiClientProvider).getStravaStatus();
      if (res.data is Map<String, dynamic>) {
        state = StravaStatus.fromMap(res.data as Map<String, dynamic>);
      } else {
        state = StravaStatus.disabled;
      }
    } catch (_) {
      state = StravaStatus.disabled;
    }
  }

  Future<String?> fetchAuthorizeUrl() async {
    try {
      final res = await _ref.read(apiClientProvider).getStravaAuthUrl();
      if (res.data is Map<String, dynamic>) {
        final url = (res.data as Map<String, dynamic>)['authorizeUrl']?.toString();
        if (url != null && url.trim().isNotEmpty) {
          return url.trim();
        }
      }
    } catch (_) {}
    return null;
  }

  Future<bool> setAutoSync(bool autoSync) async {
    try {
      final res = await _ref
          .read(apiClientProvider)
          .updateStravaPreferences(autoSync: autoSync);
      if (res.data is Map<String, dynamic>) {
        state = StravaStatus.fromMap(res.data as Map<String, dynamic>);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<bool> disconnect() async {
    try {
      final res = await _ref.read(apiClientProvider).disconnectStrava();
      if (res.data is Map<String, dynamic>) {
        state = StravaStatus.fromMap(res.data as Map<String, dynamic>);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<bool> uploadActivity(String activityId) async {
    try {
      final res = await _ref
          .read(apiClientProvider)
          .uploadActivityToStrava(activityId);
      if (res.data is Map<String, dynamic>) {
        return (res.data as Map<String, dynamic>)['success'] == true;
      }
    } catch (_) {}
    return false;
  }
}

/// Carte Strava dans Mon Compte : retourne SizedBox.shrink() tant que les clés Strava
/// ne sont pas activées sur le serveur (strictement invisible pour l'utilisateur).
class StravaAccountCard extends StatelessWidget {
  const StravaAccountCard({super.key});

  @override
  Widget build(BuildContext context) {
    try {
      ProviderScope.containerOf(context, listen: false);
    } catch (_) {
      return const SizedBox.shrink();
    }
    return const _StravaAccountCardBody();
  }
}

class _StravaAccountCardBody extends ConsumerStatefulWidget {
  const _StravaAccountCardBody();

  @override
  ConsumerState<_StravaAccountCardBody> createState() => _StravaAccountCardState();
}

class _StravaAccountCardState extends ConsumerState<_StravaAccountCardBody> {
  static const Color _stravaOrange = Color(0xFFFC4C02);
  bool _busy = false;

  Future<void> _connect() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final url = await ref.read(stravaStatusProvider.notifier).fetchAuthorizeUrl();
      if (url != null && url.isNotEmpty) {
        final uri = Uri.parse(url);
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else if (mounted) {
        final i18n = ref.read(i18nProvider.notifier);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(i18n.t('strava_err_connect'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleAutoSync(bool next) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(stravaStatusProvider.notifier).setAutoSync(next);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(stravaStatusProvider.notifier).disconnect();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(stravaStatusProvider);
    if (!status.isVisible) {
      return const SizedBox.shrink();
    }
    final i18n = ref.read(i18nProvider.notifier);
    final athleteLabel = (status.athleteName != null && status.athleteName!.trim().isNotEmpty)
        ? status.athleteName!.trim()
        : (status.athleteUsername ?? '#${status.athleteId ?? ''}');

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF141A28),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _stravaOrange.withOpacity(0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _stravaOrange.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.rowing,
                      color: _stravaOrange, size: 18),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Strava',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  i18n.t('strava_powered_by'),
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (!status.connected) ...[
              Text(
                i18n.t('strava_connect_hint'),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _busy ? null : _connect,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _stravaOrange,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    i18n.t('strava_connect_btn'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ] else ...[
              Text(
                '${i18n.t('strava_connected_as')} $athleteLabel',
                style: const TextStyle(
                  color: Colors.greenAccent,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i18n.t('strava_auto_sync_label'),
                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                    ),
                  ),
                  Switch(
                    value: status.autoSync,
                    activeColor: _stravaOrange,
                    onChanged: _busy ? null : _toggleAutoSync,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy ? null : _disconnect,
                  child: Text(
                    i18n.t('strava_disconnect_btn'),
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Bouton/badge d'envoi manuel Strava dans le détail d'une activité.
/// Strictement invisible (SizedBox.shrink) tant que Strava n'est pas activé et associé
/// (ou hors d'un ProviderScope, par exemple dans des tests widgets isolés).
class StravaActivityUploadRow extends StatelessWidget {
  final Map<String, dynamic> activity;

  const StravaActivityUploadRow({super.key, required this.activity});

  @override
  Widget build(BuildContext context) {
    try {
      ProviderScope.containerOf(context, listen: false);
    } catch (_) {
      return const SizedBox.shrink();
    }
    return _StravaActivityUploadRowBody(activity: activity);
  }
}

class _StravaActivityUploadRowBody extends ConsumerStatefulWidget {
  final Map<String, dynamic> activity;

  const _StravaActivityUploadRowBody({required this.activity});

  @override
  ConsumerState<_StravaActivityUploadRowBody> createState() =>
      _StravaActivityUploadRowState();
}

class _StravaActivityUploadRowState
    extends ConsumerState<_StravaActivityUploadRowBody> {
  static const Color _stravaOrange = Color(0xFFFC4C02);
  bool _uploading = false;
  bool _syncedLocally = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(stravaStatusProvider);
    if (!status.isVisible || !status.connected) {
      return const SizedBox.shrink();
    }

    final isSimulated = widget.activity['isSimulated'] == true ||
        widget.activity['is_simulated'] == true;
    if (isSimulated) {
      return const SizedBox.shrink();
    }

    final activityId =
        (widget.activity['activityId'] ?? widget.activity['id'] ?? '')
            .toString()
            .trim();
    if (activityId.isEmpty) {
      return const SizedBox.shrink();
    }

    final uploadStatus =
        (widget.activity['stravaUploadStatus'] ?? '').toString().toLowerCase();
    final alreadySynced = _syncedLocally ||
        (widget.activity['stravaActivityId'] != null &&
            widget.activity['stravaActivityId'].toString().isNotEmpty) ||
        uploadStatus == 'synced' ||
        uploadStatus == 'processing';

    final i18n = ref.read(i18nProvider.notifier);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          const Icon(Icons.sync_alt, color: _stravaOrange, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              alreadySynced
                  ? '✓ Strava (${i18n.t('strava_synced_label')})'
                  : 'Strava',
              style: TextStyle(
                color: alreadySynced ? _stravaOrange : Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (!alreadySynced)
            ElevatedButton(
              onPressed: _uploading
                  ? null
                  : () async {
                      setState(() => _uploading = true);
                      final ok = await ref
                          .read(stravaStatusProvider.notifier)
                          .uploadActivity(activityId);
                      if (mounted) {
                        setState(() {
                          _uploading = false;
                          if (ok) {
                            _syncedLocally = true;
                            try {
                              widget.activity['stravaUploadStatus'] = 'synced';
                            } catch (_) {}
                          }
                        });
                        if (!ok) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(i18n.t('strava_upload_err'))),
                          );
                        }
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: _stravaOrange,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                _uploading ? '...' : i18n.t('strava_send_btn'),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
        ],
      ),
    );
  }
}
