import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Centralise le mode plein écran immersif sticky et le calcul de marges
/// limitées aux découpes matérielles (encoche / poinçon caméra).
///
/// Contrairement à `SafeArea` / `MediaQuery.padding`, [cutoutOnlyPaddingOf]
/// ignore les barres système temporaires Android (heure, réseau, navigation)
/// afin qu'un glissement depuis le bord les superpose à l'application sans
/// décaler ni redimensionner l'interface.
class SystemUiHelper {
  static const SystemUiOverlayStyle overlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
    systemStatusBarContrastEnforced: false,
  );

  /// Active le mode plein écran immersif sticky et applique le style des barres.
  static Future<void> applyImmersiveSticky() async {
    SystemChrome.setSystemUIOverlayStyle(overlayStyle);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// Calcule les marges strictement nécessaires pour éviter les découpes
  /// matérielles (`DisplayFeatureType.cutout`), en ignorant les barres système
  /// temporaires.
  static EdgeInsets cutoutOnlyPaddingOf(
    BuildContext context, {
    bool left = true,
    bool top = true,
    bool right = true,
    bool bottom = true,
  }) {
    final size = MediaQuery.sizeOf(context);
    final features = MediaQuery.displayFeaturesOf(context);
    if (features.isEmpty || size.isEmpty) {
      return EdgeInsets.zero;
    }

    double padLeft = 0;
    double padTop = 0;
    double padRight = 0;
    double padBottom = 0;

    final halfW = size.width / 2;
    final halfH = size.height / 2;

    for (final feature in features) {
      if (feature.type != DisplayFeatureType.cutout) continue;
      final bounds = feature.bounds;
      if (bounds.isEmpty) continue;

      final isHorizontalEdge = bounds.width >= bounds.height;
      if (isHorizontalEdge) {
        if (top && bounds.center.dy < halfH) {
          padTop = math.max(padTop, bounds.bottom.clamp(0.0, size.height));
        } else if (bottom && bounds.center.dy >= halfH) {
          padBottom =
              math.max(padBottom, (size.height - bounds.top).clamp(0.0, size.height));
        }
      } else {
        if (left && bounds.center.dx < halfW) {
          padLeft = math.max(padLeft, bounds.right.clamp(0.0, size.width));
        } else if (right && bounds.center.dx >= halfW) {
          padRight =
              math.max(padRight, (size.width - bounds.left).clamp(0.0, size.width));
        }
      }
    }

    return EdgeInsets.fromLTRB(padLeft, padTop, padRight, padBottom);
  }
}
