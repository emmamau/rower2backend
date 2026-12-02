import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../core/theme/app_theme.dart';
import '../models/live_racer_metric.dart';
import '../models/regatta_preferences.dart';

/// Vue 3D immersive du plan d'eau via Three.js (WebGL2) dans une WebView locale.
/// Repli automatique vers la vue 2D si WebGL2 n'est pas supporté sur l'appareil.
class RegattaWater3DView extends StatefulWidget {
  final List<LiveRacerMetric> racers;
  final int targetDistance;
  final String myUserId;
  final String? followedUserId;
  final bool isRaceActive;
  final KayakCustomization myKayakCustomization;
  final RegattaPreferences regattaPreferences;
  final VoidCallback onWebGlUnsupported;

  const RegattaWater3DView({
    super.key,
    required this.racers,
    required this.targetDistance,
    required this.myUserId,
    this.followedUserId,
    required this.isRaceActive,
    required this.myKayakCustomization,
    required this.regattaPreferences,
    required this.onWebGlUnsupported,
  });

  @override
  State<RegattaWater3DView> createState() => _RegattaWater3DViewState();
}

class _RegattaWater3DViewState extends State<RegattaWater3DView> {
  late final WebViewController _controller;
  Timer? _syncTimer;
  bool _isSceneReady = false;
  bool _hasReportedUnsupported = false;
  String _lastSettingsJson = '';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF081322))
      ..addJavaScriptChannel(
        'Regatta3DBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          try {
            final decoded = jsonDecode(msg.message);
            if (decoded is Map) {
              final type = decoded['type']?.toString();
              if (type == 'ready') {
                if (mounted) {
                  setState(() => _isSceneReady = true);
                  _pushSettings(force: true);
                  _pushState();
                }
              } else if (type == 'webgl_unsupported') {
                if (!_hasReportedUnsupported) {
                  _hasReportedUnsupported = true;
                  widget.onWebGlUnsupported();
                }
              }
            }
          } catch (_) {}
        },
      )
      ..loadFlutterAsset('assets/regatta_3d/index.html');

    _syncTimer = Timer.periodic(const Duration(milliseconds: 66), (_) {
      if (_isSceneReady) {
        _pushState();
      }
    });
  }

  @override
  void didUpdateWidget(covariant RegattaWater3DView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isSceneReady) {
      _pushSettings();
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  void _pushSettings({bool force = false}) {
    final prefs = widget.regattaPreferences;
    final map = <String, dynamic>{
      'cameraMode': prefs.cameraMode3D.name,
      'quality': prefs.quality3D.name,
      'lighting': prefs.lighting3D.name,
      'myNamePosition': prefs.myNamePosition.name,
      'opponentNamePosition': prefs.opponentNamePosition.name,
    };
    final encoded = jsonEncode(map);
    if (!force && encoded == _lastSettingsJson) return;
    _lastSettingsJson = encoded;
    _controller.runJavaScript('if(window.updateRegattaSettings)window.updateRegattaSettings($encoded);');
  }

  void _pushState() {
    final racersPayload = <Map<String, dynamic>>[];
    for (final r in widget.racers) {
      final isMe = r.userId == widget.myUserId;
      racersPayload.add({
        'userId': r.userId,
        'name': r.name,
        'lane': r.lane,
        'dist': r.dist,
        'exactDist': r.exactDist,
        'speedMs': r.speedMs ?? 0.0,
        'spm': r.spm,
        'watts': r.watts,
        'kayak': isMe ? widget.myKayakCustomization.toMap() : r.kayak,
      });
    }

    final payload = jsonEncode({
      'targetDistance': widget.targetDistance > 0 ? widget.targetDistance : 2000,
      'myUserId': widget.myUserId,
      'followedUserId': (widget.followedUserId != null && widget.followedUserId!.isNotEmpty)
          ? widget.followedUserId
          : widget.myUserId,
      'isRaceActive': widget.isRaceActive,
      'racers': racersPayload,
    });

    _controller.runJavaScript('if(window.updateRegattaState)window.updateRegattaState($payload);');
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        WebViewWidget(controller: _controller),
        if (!_isSceneReady)
          Container(
            color: const Color(0xFF081322),
            alignment: Alignment.center,
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: AppColors.cyan, strokeWidth: 2.5),
                SizedBox(height: 12),
                Text(
                  'Chargement du bassin 3D...',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
