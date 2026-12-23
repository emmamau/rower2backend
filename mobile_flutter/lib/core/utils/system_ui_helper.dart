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
    return computeCutoutOnlyPadding(
      size: MediaQuery.sizeOf(context),
      displayFeatures: MediaQuery.displayFeaturesOf(context),
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );
  }

  /// Implémentation pure de [cutoutOnlyPaddingOf].
  ///
  /// Rattache chaque découpe au bord d'écran le plus proche plutôt que de se
  /// fier au ratio largeur/hauteur (un poinçon caméra circulaire/carré sur le
  /// bord gauche ou droit en paysage a `width >= height` et pourrait sinon
  /// être confondu avec une découpe haute ou basse, générant une marge
  /// verticale égale à la moitié de l'écran).
  @visibleForTesting
  static EdgeInsets computeCutoutOnlyPadding({
    required Size size,
    required List<DisplayFeature> displayFeatures,
    bool left = true,
    bool top = true,
    bool right = true,
    bool bottom = true,
  }) {
    if (displayFeatures.isEmpty || size.isEmpty) {
      return EdgeInsets.zero;
    }

    double padLeft = 0;
    double padTop = 0;
    double padRight = 0;
    double padBottom = 0;

    final isLandscape = size.width >= size.height;

    for (final feature in displayFeatures) {
      if (feature.type != DisplayFeatureType.cutout) continue;
      final bounds = feature.bounds;
      if (bounds.isEmpty) continue;

      final distLeft = bounds.left.clamp(0.0, size.width);
      final distRight = (size.width - bounds.right).clamp(0.0, size.width);
      final distTop = bounds.top.clamp(0.0, size.height);
      final distBottom = (size.height - bounds.bottom).clamp(0.0, size.height);

      final minHorizontal = math.min(distLeft, distRight);
      final minVertical = math.min(distTop, distBottom);

      // Sur un coin équidistant, on privilégie les bords latéraux en paysage
      // (pour préserver la hauteur de la vue 3D/HUD) et haut/bas en portrait.
      final useHorizontalEdge = isLandscape
          ? minHorizontal <= minVertical
          : minHorizontal < minVertical;

      if (useHorizontalEdge) {
        if (distLeft <= distRight) {
          if (left) {
            padLeft = math.max(padLeft, bounds.right.clamp(0.0, size.width));
          }
        } else {
          if (right) {
            padRight = math.max(
              padRight,
              (size.width - bounds.left).clamp(0.0, size.width),
            );
          }
        }
      } else {
        if (distTop <= distBottom) {
          if (top) {
            padTop = math.max(padTop, bounds.bottom.clamp(0.0, size.height));
          }
        } else {
          if (bottom) {
            padBottom = math.max(
              padBottom,
              (size.height - bounds.top).clamp(0.0, size.height),
            );
          }
        }
      }
    }

    return EdgeInsets.fromLTRB(padLeft, padTop, padRight, padBottom);
  }
}
