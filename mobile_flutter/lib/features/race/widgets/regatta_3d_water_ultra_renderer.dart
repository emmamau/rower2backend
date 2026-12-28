import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../models/regatta_preferences.dart';
import 'regatta_3d_scenery_renderer.dart';

/// Profil optique d'eau propre à chaque ville / plan d'eau pour le rendu 3D Ultra.
/// Contrôle la transparence (visibilité du fond & caustiques), la teinte du lit,
/// la puissance des ombres de quais/ponts et la palette de reflets architecturaux.
class WaterOpticalProfile3D {
  /// Clarté / transparence de l'eau (0.0 = opaque limoneux, 1.0 = cristallin).
  final double clarity;

  /// Couleur du fond près des rives / faibles profondeurs (visible par transparence).
  final Color bedShallowColor;

  /// Couleur du fond au centre du chenal profond.
  final Color bedDeepColor;

  /// Teinte des caustiques lumineuses réfractées sous la surface.
  final Color causticColor;

  /// Intensité des caustiques (modulée par la luminosité solaire).
  final double causticIntensity;

  /// Opacité maximale de l'ombre portée des quais / rives sur l'eau.
  final double bankShadowStrength;

  /// Portée latérale (en mètres monde) de l'ombre des quais côté ombragé.
  final double bankShadowWidthM;

  /// Clarté des reflets verticaux des façades / berges (1.0 = canal calme miroir).
  final double mirrorStrength;

  /// Nervosité du clapot de surface (0.6 = canal calme, 1.35 = estuaire/port).
  final double chopAmplitude;

  /// Présence d'ombres transversales périodiques (ponts / arches / canopées).
  final bool hasBridgeShadows;

  /// Espacement (en mètres) des bandes d'ombres transversales sur l'eau.
  final double bridgeShadowSpacingM;

  /// Palette de reflets architecturaux / lumineux projetés sur les rives.
  final List<Color> reflectionPalette;

  /// Couleur des colonnes lumineuses de lampadaires / monuments la nuit ou au crépuscule.
  final List<Color> nightLampPalette;

  const WaterOpticalProfile3D({
    required this.clarity,
    required this.bedShallowColor,
    required this.bedDeepColor,
    required this.causticColor,
    required this.causticIntensity,
    required this.bankShadowStrength,
    required this.bankShadowWidthM,
    required this.mirrorStrength,
    required this.chopAmplitude,
    required this.hasBridgeShadows,
    required this.bridgeShadowSpacingM,
    required this.reflectionPalette,
    required this.nightLampPalette,
  });

  factory WaterOpticalProfile3D.forScenery(
    Regatta3DScenery scenery,
    LightingTheme3D theme,
  ) {
    final bool isNight = theme.isNight;
    final bool isSunset = theme.isSunset;

    switch (scenery) {
      case Regatta3DScenery.venice:
        return WaterOpticalProfile3D(
          clarity: 0.74,
          bedShallowColor: const Color(0xFF2AA89B),
          bedDeepColor: const Color(0xFF052E33),
          causticColor: isSunset
              ? const Color(0xFFFFD699)
              : const Color(0xFF80F5E8),
          causticIntensity: isNight ? 0.14 : 0.42,
          bankShadowStrength: 0.52,
          bankShadowWidthM: 5.8,
          mirrorStrength: 0.92,
          chopAmplitude: 0.68,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 120.0,
          reflectionPalette: const [
            Color(0xFFD97757), // Terrecuite vénitienne
            Color(0xFFE8B86D), // Ocre palais
            Color(0xFFA94442), // Rouge vénitien
            Color(0xFFEFE6D5), // Marbre d'Istrie
          ],
          nightLampPalette: const [
            Color(0xFFFFCA64),
            Color(0xFFFF9E44),
            Color(0xFFFFE0A3),
          ],
        );

      case Regatta3DScenery.paris:
        return WaterOpticalProfile3D(
          clarity: 0.52,
          bedShallowColor: const Color(0xFF2E707A),
          bedDeepColor: const Color(0xFF082230),
          causticColor: isSunset
              ? const Color(0xFFFFC98B)
              : const Color(0xFF9DE6F2),
          causticIntensity: isNight ? 0.10 : 0.28,
          bankShadowStrength: 0.50,
          bankShadowWidthM: 5.6,
          mirrorStrength: 0.80,
          chopAmplitude: 0.85,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 145.0,
          reflectionPalette: const [
            Color(0xFFE5D9C3), // Pierre de taille haussmannienne
            Color(0xFF607080), // Toits d'ardoise
            Color(0xFFCBB68C), // Quais de Seine
            Color(0xFF2F5E3F), // Platanes des quais
          ],
          nightLampPalette: const [
            Color(0xFFFFD075), // Doré Tour Eiffel / réverbères
            Color(0xFFFFB24D),
            Color(0xFF7AD7F0),
          ],
        );

      case Regatta3DScenery.newYork:
        return WaterOpticalProfile3D(
          clarity: 0.42,
          bedShallowColor: const Color(0xFF1F586E),
          bedDeepColor: const Color(0xFF051829),
          causticColor: isSunset
              ? const Color(0xFFFFB07A)
              : const Color(0xFF7AD3F0),
          causticIntensity: isNight ? 0.08 : 0.22,
          bankShadowStrength: 0.56,
          bankShadowWidthM: 6.4,
          mirrorStrength: 0.72,
          chopAmplitude: 1.28,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 170.0,
          reflectionPalette: const [
            Color(0xFF7AB3D9), // Verre gratte-ciels
            Color(0xFF4A657A), // Acier Manhattan
            Color(0xFF9C5A4B), // Briques Brooklyn
            Color(0xFFBCCBD6), // Reflets ciel / tours
          ],
          nightLampPalette: const [
            Color(0xFF00E5FF), // Néons cyan
            Color(0xFFFF4D8D), // Néons magenta
            Color(0xFFFFD54F), // Tours dorées
          ],
        );

      case Regatta3DScenery.cairo:
        return WaterOpticalProfile3D(
          clarity: 0.68,
          bedShallowColor: const Color(0xFF56A896),
          bedDeepColor: const Color(0xFF093038),
          causticColor: const Color(0xFFFFE29A), // Réfractions solaires chaudes du Nil
          causticIntensity: isNight ? 0.12 : 0.44,
          bankShadowStrength: 0.44,
          bankShadowWidthM: 4.8,
          mirrorStrength: 0.78,
          chopAmplitude: 0.80,
          hasBridgeShadows: false,
          bridgeShadowSpacingM: 180.0,
          reflectionPalette: const [
            Color(0xFFE6C38E), // Grès doré / pyramides
            Color(0xFFD49E5A), // Sable des rives
            Color(0xFF2E7D4B), // Palmiers du Nil
            Color(0xFFF2D29B), // Façades ocre
          ],
          nightLampPalette: const [
            Color(0xFFFFB74D),
            Color(0xFFFFD54F),
            Color(0xFF40C4FF),
          ],
        );

      case Regatta3DScenery.london:
        return WaterOpticalProfile3D(
          clarity: 0.38,
          bedShallowColor: const Color(0xFF234D59),
          bedDeepColor: const Color(0xFF061824),
          causticColor: isSunset
              ? const Color(0xFFFFC18A)
              : const Color(0xFF8CBCD1),
          causticIntensity: isNight ? 0.08 : 0.18,
          bankShadowStrength: 0.56,
          bankShadowWidthM: 6.2,
          mirrorStrength: 0.74,
          chopAmplitude: 1.15,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 135.0,
          reflectionPalette: const [
            Color(0xFFC7C9C4), // Pierre de Portland
            Color(0xFF8E4A3E), // Brique londonienne
            Color(0xFFD9AE5F), // Big Ben / Westminster
            Color(0xFF556B7D), // Verre City
          ],
          nightLampPalette: const [
            Color(0xFFFFC46B), // Ambre Tamise
            Color(0xFFFF5252), // Accents rouges / London Eye
            Color(0xFF64B5F6),
          ],
        );

      case Regatta3DScenery.istanbul:
        return WaterOpticalProfile3D(
          clarity: 0.78,
          bedShallowColor: const Color(0xFF1EB8C4), // Bosphore turquoise cristallin
          bedDeepColor: const Color(0xFF042238),
          causticColor: isSunset
              ? const Color(0xFFFFCC80)
              : const Color(0xFF80F4FF),
          causticIntensity: isNight ? 0.14 : 0.45,
          bankShadowStrength: 0.48,
          bankShadowWidthM: 5.2,
          mirrorStrength: 0.82,
          chopAmplitude: 1.12,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 165.0,
          reflectionPalette: const [
            Color(0xFF9CB5C9), // Coupoles argentées
            Color(0xFFC86D52), // Maisons ottomanes
            Color(0xFFE8D5B7), // Palais Dolmabahçe
            Color(0xFF26C6DA), // Reflet Bosphore
          ],
          nightLampPalette: const [
            Color(0xFFFFD166), // Minarets illuminés
            Color(0xFF7C4DFF), // Pont du Bosphore
            Color(0xFF00E5FF),
          ],
        );

      case Regatta3DScenery.budapest:
        return WaterOpticalProfile3D(
          clarity: 0.50,
          bedShallowColor: const Color(0xFF33737D),
          bedDeepColor: const Color(0xFF082033),
          causticColor: const Color(0xFFFFD485), // Éclats dorés du Danube
          causticIntensity: isNight ? 0.12 : 0.32,
          bankShadowStrength: 0.54,
          bankShadowWidthM: 6.0,
          mirrorStrength: 0.86,
          chopAmplitude: 0.90,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 140.0,
          reflectionPalette: const [
            Color(0xFFF0CFA0), // Parlement crème doré
            Color(0xFF5B8A7B), // Coupoles vert-de-gris
            Color(0xFFFFAE52), // Reflet doré du Danube
            Color(0xFFC26A4A), // Toits de Buda
          ],
          nightLampPalette: const [
            Color(0xFFFFD166), // Or emblématique du Parlement
            Color(0xFFFF9F43),
            Color(0xFFFFE599),
          ],
        );

      case Regatta3DScenery.phnomPenh:
        return WaterOpticalProfile3D(
          clarity: 0.34,
          bedShallowColor: const Color(0xFF4F7D5E), // Eaux riches du Mékong
          bedDeepColor: const Color(0xFF142E28),
          causticColor: const Color(0xFFFFDF9E),
          causticIntensity: isNight ? 0.08 : 0.22,
          bankShadowStrength: 0.48,
          bankShadowWidthM: 5.4,
          mirrorStrength: 0.76,
          chopAmplitude: 0.78,
          hasBridgeShadows: false,
          bridgeShadowSpacingM: 180.0,
          reflectionPalette: const [
            Color(0xFFF2BC4B), // Toits dorés du Palais Royal
            Color(0xFF2B7A44), // Végétation tropicale
            Color(0xFFE88D4F), // Safran / temples
            Color(0xFFEBD9B4), // Façades coloniales
          ],
          nightLampPalette: const [
            Color(0xFFFFD166),
            Color(0xFFFFAB40),
            Color(0xFF69F0AE),
          ],
        );

      case Regatta3DScenery.delft:
        return WaterOpticalProfile3D(
          clarity: 0.58,
          bedShallowColor: const Color(0xFF29787A),
          bedDeepColor: const Color(0xFF06232B),
          causticColor: isSunset
              ? const Color(0xFFFFD090)
              : const Color(0xFFA2EDF0),
          causticIntensity: isNight ? 0.11 : 0.30,
          bankShadowStrength: 0.50,
          bankShadowWidthM: 5.2,
          mirrorStrength: 0.96, // Canal calme miroir
          chopAmplitude: 0.58,
          hasBridgeShadows: true,
          bridgeShadowSpacingM: 115.0,
          reflectionPalette: const [
            Color(0xFFA84A3B), // Briques hollandaises
            Color(0xFFD9A66C), // Pignons ocre
            Color(0xFF337A42), // Tilleuls des canaux
            Color(0xFFEBE4D5), // Encadrements blancs
          ],
          nightLampPalette: const [
            Color(0xFFFFD180),
            Color(0xFFE68A5C),
            Color(0xFFFFE8A3),
          ],
        );

      case Regatta3DScenery.nature:
        return WaterOpticalProfile3D(
          clarity: 0.82,
          bedShallowColor: const Color(0xFF2CC4C9), // Lac alpin / bassin olympique cristallin
          bedDeepColor: const Color(0xFF04253D),
          causticColor: isSunset
              ? const Color(0xFFFFD49E)
              : const Color(0xFF9DF7FF),
          causticIntensity: isNight ? 0.15 : 0.48,
          bankShadowStrength: 0.42,
          bankShadowWidthM: 4.6,
          mirrorStrength: 0.84,
          chopAmplitude: 0.76,
          hasBridgeShadows: false,
          bridgeShadowSpacingM: 180.0,
          reflectionPalette: const [
            Color(0xFF236B40), // Conifères alpins
            Color(0xFF4A9956), // Berges verdoyantes
            Color(0xFF5C768D), // Sommets / roches
            Color(0xFF81D4FA), // Reflet azur
          ],
          nightLampPalette: const [
            Color(0xFFB3E5FC),
            Color(0xFF4DD0E1),
            Color(0xFFFFE082),
          ],
        );
    }
  }
}

/// Moteur de rendu aquatique haute fidélité (mode Qualité Ultra, 60 FPS) :
/// - Transparence par profondeur & angle de Fresnel (fond visible près des berges)
/// - Réseau de caustiques réfractées animées sous la surface
/// - Ombres portées directionnelles des quais, rives et ponts selon la position du soleil
/// - Reflets verticaux ondulés des façades urbaines et illuminations nocturnes
/// - Facettes de vagues 3D ombrées (creux sombres + crêtes spéculaires) et écume de berge.
class Regatta3DWaterUltraRenderer {
  final Regatta3DScenery scenery;
  final LightingTheme3D theme;
  final ProjectFn project;
  final Vec3 camPos;
  final int maxLanes;
  final double elapsed;
  final WaterOpticalProfile3D profile;
  final ui.FragmentShader? gpuWaterShader;
  final double drsScale;

  final Paint _fillPaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke;
  final Path _path = Path();

  Regatta3DWaterUltraRenderer({
    required this.scenery,
    required this.theme,
    required this.project,
    required this.camPos,
    required this.maxLanes,
    required this.elapsed,
    this.gpuWaterShader,
    this.drsScale = 1.0,
  }) : profile = WaterOpticalProfile3D.forScenery(scenery, theme);

  double get _shoreZ => maxLanes * 6.5 * 0.5 + 5.5;

  /// Dessine la surface d'eau ULTRA :
  /// - Passe GPU FragmentShader `mediump` (double normal map + Fresnel + reflection probe + height fog)
  ///   lorsque disponible (1 seul draw call de surface), avec fallback procédural transparent sinon.
  /// - Couches ciblées d'ombres de quais/ponts et reflets architecturaux (modulés par DRS).
  void drawUltraWaterSurface(
    Canvas canvas,
    Size size,
    double horizonY,
    Proj3D? sunProj,
  ) {
    final waterH = math.max(1.0, size.height - horizonY);
    final waterRect = Rect.fromLTWH(0, horizonY, size.width, waterH);

    if (gpuWaterShader != null) {
      // Passe GPU unique en mediump (fp16) : Normal Maps défilantes + Fresnel + Reflection Probe + Height Fog
      _fillPaint
        ..shader = gpuWaterShader
        ..color = Colors.white;
      canvas.drawRect(waterRect, _fillPaint);
      _fillPaint.shader = null;
    } else {
      // Fallback procédural haute fidélité (tests unitaires / avant fin de chargement asynchrone)
      final fresnelHorizon = Color.lerp(
        theme.waterShallow,
        theme.skyHorizon,
        theme.isNight ? 0.34 : 0.56,
      )!;
      final fresnelMidSky = Color.lerp(
        theme.waterShallow,
        theme.skyMid,
        theme.isNight ? 0.20 : 0.30,
      )!;
      final deepBedBlend = Color.lerp(
        theme.waterDeep,
        profile.bedDeepColor,
        profile.clarity * (theme.isNight ? 0.25 : 0.58),
      )!;
      final foregroundTranslucent = Color.lerp(
        deepBedBlend,
        profile.bedShallowColor,
        profile.clarity * (theme.isNight ? 0.08 : 0.22),
      )!;

      _fillPaint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.12, 0.36, 0.72, 1.0],
        colors: [
          fresnelHorizon,
          fresnelMidSky,
          theme.waterShallow,
          deepBedBlend,
          foregroundTranslucent,
        ],
      ).createShader(waterRect);
      canvas.drawRect(waterRect, _fillPaint);
      _fillPaint.shader = null;
    }

    // 2. Transparence des hauts-fonds le long des deux berges (fond visible à travers l'eau)
    _drawShallowTransparencyBands(canvas, horizonY);

    // 3. Caustiques lumineuses réfractées sous la surface de l'eau
    _drawUnderwaterCaustics(canvas, horizonY);

    // 4. Reflet diffus de la silhouette de la ville / horizon juste sous la ligne d'horizon
    _drawHorizonSkylineReflection(canvas, size, horizonY);

    // 5. Ombres portées directionnelles des quais, berges et ponts sur le plan d'eau
    _drawBankAndBridgeShadows(canvas, horizonY);

    // 6. Reflets verticaux ondulés des façades urbaines & lampadaires de chaque ville
    _drawCityBankReflections(canvas, horizonY);

    // 7. Facettes de vagues 3D ombrées (creux sombres + crêtes éclairées)
    _drawShadedWaveFacets(canvas, horizonY);

    // 8. Ménisque lumineux & légère écume léchant le pied des quais / berges
    _drawShorelineMeniscus(canvas, horizonY);

    // 9. Reflet spéculaire haute définition du soleil / de la lune (halo + scintillements)
    if (sunProj != null) {
      _drawUltraSunPath(canvas, size, horizonY, waterH, sunProj);
    }
  }

  void _drawShallowTransparencyBands(Canvas canvas, double horizonY) {
    final clarityAlpha = (profile.clarity * (theme.isNight ? 0.14 : 0.34)).clamp(0.06, 0.36);
    final startX = math.max(-20.0, camPos.x - 12.0);
    final endX = camPos.x + 150.0;
    const segs = 10;
    final stepX = (endX - startX) / segs;

    // La rive exposée au soleil révèle davantage le fond translucide
    final sunSide = theme.sunDir.z >= 0 ? -1.0 : 1.0;

    for (final side in const [-1.0, 1.0]) {
      final isSunlitBank = side == sunSide;
      final bandWidth = isSunlitBank ? 5.2 : 3.4;
      final sideBoost = isSunlitBank ? 1.15 : 0.72;

      for (int i = 0; i < segs; i++) {
        final x0 = startX + i * stepX;
        final x1 = x0 + stepX;
        final zOuter = side * _shoreZ;
        final zInner = side * (_shoreZ - bandWidth);

        final p0o = project(Vec3(x0, 0.0, zOuter));
        final p1o = project(Vec3(x1, 0.0, zOuter));
        final p1i = project(Vec3(x1, 0.0, zInner));
        final p0i = project(Vec3(x0, 0.0, zInner));
        if (p0o == null || p1o == null || p1i == null || p0i == null) continue;
        if (p0o.pt.dy <= horizonY && p1o.pt.dy <= horizonY) continue;

        final avgDepth = (p0o.depth + p1o.depth) * 0.5;
        final fogFade = (1.0 - (avgDepth / 155.0)).clamp(0.0, 1.0);
        if (fogFade <= 0.04) continue;

        _path
          ..reset()
          ..moveTo(p0o.pt.dx, p0o.pt.dy)
          ..lineTo(p1o.pt.dx, p1o.pt.dy)
          ..lineTo(p1i.pt.dx, p1i.pt.dy)
          ..lineTo(p0i.pt.dx, p0i.pt.dy)
          ..close();

        final shallowCol = theme.shade(profile.bedShallowColor, isSunlitBank ? 1.05 : 0.78);
        final rect = _path.getBounds();
        if (rect.width <= 1 || rect.height <= 1) continue;
        _fillPaint.shader = LinearGradient(
          begin: side < 0 ? Alignment.centerLeft : Alignment.centerRight,
          end: side < 0 ? Alignment.centerRight : Alignment.centerLeft,
          colors: [
            shallowCol.withOpacity((clarityAlpha * sideBoost * fogFade).clamp(0.0, 0.42)),
            shallowCol.withOpacity(0.0),
          ],
        ).createShader(rect);
        canvas.drawPath(_path, _fillPaint);
      }
    }
    _fillPaint.shader = null;
  }

  void _drawUnderwaterCaustics(Canvas canvas, double horizonY) {
    final intensity = profile.causticIntensity * (theme.isNight ? 0.55 : 1.0);
    if (intensity <= 0.05) return;

    final baseX = (camPos.x / 6.0).floor() * 6.0;
    const rows = 16;
    const cols = 6;
    final halfSpanZ = _shoreZ - 1.4;

    _strokePaint
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (int r = 0; r < rows; r++) {
      final wx = baseX + r * 6.0;
      for (int c = 0; c < cols; c++) {
        final tZ = (c + 0.5) / cols;
        final wz = -halfSpanZ + tZ * (halfSpanZ * 2.0);
        // Caustiques plus marquées vers les rives peu profondes et le premier plan
        final edgeFactor = 0.55 + 0.45 * (wz.abs() / math.max(1.0, halfSpanZ));
        final driftX = math.sin(elapsed * 1.45 + r * 0.9 + c * 1.7) * 0.85;
        final driftZ = math.cos(elapsed * 1.20 + r * 1.3 - c * 1.1) * 0.75;

        final center = project(Vec3(wx + driftX, -0.02, wz + driftZ));
        if (center == null || center.pt.dy <= horizonY + 4 || center.depth > 105.0) {
          continue;
        }
        // Fresnel : à angle rasant (loin), les caustiques sous-marines s'estompent
        final depthFade = math.pow((1.0 - (center.depth / 105.0)).clamp(0.0, 1.0), 1.45).toDouble();
        if (depthFade <= 0.04) continue;

        final pulse = 0.55 + 0.45 * math.sin(elapsed * 2.6 + r * 1.9 + c * 2.3);
        final alpha = (intensity * edgeFactor * depthFade * pulse * 0.52).clamp(0.0, 0.28);
        if (alpha <= 0.015) continue;

        final rx = (center.scale * (0.95 + 0.30 * pulse)).clamp(4.0, 34.0);
        final ry = (center.scale * (0.24 + 0.08 * pulse)).clamp(1.2, 9.5);

        // Maille lumineuse en losange organique (réfraction solaire sous-marine)
        _strokePaint
          ..color = profile.causticColor.withOpacity(alpha)
          ..strokeWidth = (center.scale * 0.042).clamp(0.7, 1.9);
        _path
          ..reset()
          ..moveTo(center.pt.dx - rx, center.pt.dy)
          ..quadraticBezierTo(
            center.pt.dx,
            center.pt.dy - ry * 1.15,
            center.pt.dx + rx,
            center.pt.dy,
          )
          ..quadraticBezierTo(
            center.pt.dx,
            center.pt.dy + ry * 1.15,
            center.pt.dx - rx,
            center.pt.dy,
          );
        canvas.drawPath(_path, _strokePaint);

        // Petit nœud lumineux d'intersection de caustiques sur 1 maille sur 2
        if ((r + c).isEven && depthFade > 0.22) {
          _fillPaint.color = profile.causticColor.withOpacity((alpha * 0.65).clamp(0.0, 0.20));
          canvas.drawOval(
            Rect.fromCenter(center: center.pt, width: rx * 0.65, height: ry * 0.72),
            _fillPaint,
          );
        }
      }
    }
  }

  void _drawHorizonSkylineReflection(Canvas canvas, Size size, double horizonY) {
    final bandH = (size.height * 0.13).clamp(24.0, 74.0);
    final bandRect = Rect.fromLTWH(0, horizonY, size.width, bandH);
    final baseTone = theme.isNight
        ? Color.lerp(theme.waterDeep, profile.nightLampPalette.first, 0.16)!
        : Color.lerp(theme.mountainColor, profile.reflectionPalette.first, 0.35)!;

    _fillPaint.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        baseTone.withOpacity(theme.isNight ? 0.26 : 0.22),
        baseTone.withOpacity(0.0),
      ],
    ).createShader(bandRect);
    canvas.drawRect(bandRect, _fillPaint);
    _fillPaint.shader = null;

    // Bandes horizontales scintillantes reflétant la skyline lointaine
    const slices = 7;
    for (int i = 0; i < slices; i++) {
      final t = (i + 0.5) / slices;
      final sy = horizonY + 2.0 + t * t * bandH * 0.88;
      final waveShift = math.sin(elapsed * (2.2 + profile.chopAmplitude) + i * 1.6) * (6.0 + t * 14.0);
      final col = theme.lightsOn
          ? profile.nightLampPalette[i % profile.nightLampPalette.length]
          : profile.reflectionPalette[i % profile.reflectionPalette.length];
      final sw = size.width * (0.14 + ((i * 19) % 16) / 100.0);
      final sx = (((i * 173.0 + camPos.x * 0.15) % (size.width * 0.92)) + size.width * 0.04) + waveShift;
      final alpha = ((theme.lightsOn ? 0.16 : 0.11) * (1.0 - t * 0.75) * profile.mirrorStrength).clamp(0.0, 0.20);
      _fillPaint.color = col.withOpacity(alpha);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(sx, sy), width: sw, height: 1.8 + t * 2.4),
        _fillPaint,
      );
    }
  }

  void _drawBankAndBridgeShadows(Canvas canvas, double horizonY) {
    final startX = math.max(-20.0, camPos.x - 14.0);
    final endX = camPos.x + 190.0;
    const segs = 12;
    final stepX = (endX - startX) / segs;

    // La rive du côté du soleil bloque les rayons et projette une ombre plus large sur l'eau
    final shadowCastSide = theme.sunDir.z >= 0 ? 1.0 : -1.0;
    final shadowBaseColor = theme.isNight
        ? const Color(0xFF01050D)
        : Color.lerp(const Color(0xFF020B16), theme.waterDeep, 0.30)!;

    for (final side in const [-1.0, 1.0]) {
      final isCastSide = side == shadowCastSide;
      // Largeur d'ombre plus longue au coucher du soleil (soleil rasant)
      final sunElevationBoost = theme.isSunset ? 1.38 : (theme.isNight ? 0.82 : 1.0);
      final widthM = (isCastSide ? profile.bankShadowWidthM : profile.bankShadowWidthM * 0.42) *
          sunElevationBoost;
      final strength = profile.bankShadowStrength *
          (isCastSide ? 1.0 : 0.62) *
          (theme.isNight ? 0.78 : 1.0);

      for (int i = 0; i < segs; i++) {
        final x0 = startX + i * stepX;
        final x1 = x0 + stepX;
        final wobble0 = math.sin(x0 * 0.09 + elapsed * 1.6 + side) * 0.45;
        final wobble1 = math.sin(x1 * 0.09 + elapsed * 1.6 + side) * 0.45;

        final p0o = project(Vec3(x0, 0.0, side * _shoreZ));
        final p1o = project(Vec3(x1, 0.0, side * _shoreZ));
        final p1i = project(Vec3(x1, 0.0, side * (_shoreZ - widthM + wobble1)));
        final p0i = project(Vec3(x0, 0.0, side * (_shoreZ - widthM + wobble0)));
        if (p0o == null || p1o == null || p1i == null || p0i == null) continue;
        if (p0o.pt.dy <= horizonY && p1o.pt.dy <= horizonY) continue;

        final avgDepth = (p0o.depth + p1o.depth) * 0.5;
        final fogFade = (1.0 - (avgDepth / 195.0)).clamp(0.0, 1.0);
        if (fogFade <= 0.04) continue;

        // 1. Pénombre large dégradée depuis le quai vers le chenal
        _path
          ..reset()
          ..moveTo(p0o.pt.dx, p0o.pt.dy)
          ..lineTo(p1o.pt.dx, p1o.pt.dy)
          ..lineTo(p1i.pt.dx, p1i.pt.dy)
          ..lineTo(p0i.pt.dx, p0i.pt.dy)
          ..close();

        final bounds = _path.getBounds();
        if (bounds.width <= 1 || bounds.height <= 1) continue;
        _fillPaint.shader = LinearGradient(
          begin: side < 0 ? Alignment.centerLeft : Alignment.centerRight,
          end: side < 0 ? Alignment.centerRight : Alignment.centerLeft,
          stops: const [0.0, 0.42, 1.0],
          colors: [
            shadowBaseColor.withOpacity((strength * fogFade).clamp(0.0, 0.62)),
            shadowBaseColor.withOpacity((strength * 0.45 * fogFade).clamp(0.0, 0.34)),
            shadowBaseColor.withOpacity(0.0),
          ],
        ).createShader(bounds);
        canvas.drawPath(_path, _fillPaint);
      }
    }
    _fillPaint.shader = null;

    // 2. Bandes d'ombres transversales subtiles (ponts / arches urbains)
    if (profile.hasBridgeShadows && !theme.isNight) {
      final spacing = profile.bridgeShadowSpacingM;
      final firstBridge = ((camPos.x - 15.0) / spacing).floor() * spacing + spacing * 0.5;
      for (double bx = firstBridge; bx < camPos.x + 175.0; bx += spacing) {
        if (bx < 15.0) continue;
        final halfBand = 5.5 + (theme.isSunset ? 3.0 : 0.0);
        final pL0 = project(Vec3(bx - halfBand, 0.0, -_shoreZ));
        final pR0 = project(Vec3(bx - halfBand, 0.0, _shoreZ));
        final pR1 = project(Vec3(bx + halfBand, 0.0, _shoreZ));
        final pL1 = project(Vec3(bx + halfBand, 0.0, -_shoreZ));
        if (pL0 == null || pR0 == null || pR1 == null || pL1 == null) continue;
        if (pL0.pt.dy <= horizonY + 2 && pL1.pt.dy <= horizonY + 2) continue;

        final avgDepth = (pL0.depth + pL1.depth) * 0.5;
        final fogFade = (1.0 - (avgDepth / 175.0)).clamp(0.0, 1.0);
        if (fogFade <= 0.05) continue;

        _path
          ..reset()
          ..moveTo(pL0.pt.dx, pL0.pt.dy)
          ..lineTo(pR0.pt.dx, pR0.pt.dy)
          ..lineTo(pR1.pt.dx, pR1.pt.dy)
          ..lineTo(pL1.pt.dx, pL1.pt.dy)
          ..close();

        final bounds = _path.getBounds();
        if (bounds.width <= 1 || bounds.height <= 1) continue;
        final bAlpha = (0.24 * fogFade * (theme.isSunset ? 1.15 : 1.0)).clamp(0.0, 0.30);
        _fillPaint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.5, 1.0],
          colors: [
            shadowBaseColor.withOpacity(0.0),
            shadowBaseColor.withOpacity(bAlpha),
            shadowBaseColor.withOpacity(0.0),
          ],
        ).createShader(bounds);
        canvas.drawPath(_path, _fillPaint);
      }
      _fillPaint.shader = null;
    }
  }

  void _drawCityBankReflections(Canvas canvas, double horizonY) {
    final baseX = (camPos.x / 14.0).floor() * 14.0;
    const steps = 14;
    final palette = profile.reflectionPalette;
    final lampPalette = profile.nightLampPalette;

    for (final side in const [-1.0, 1.0]) {
      for (int i = 0; i < steps; i++) {
        final rx = baseX + i * 14.0;
        final pAnchor = project(Vec3(rx, 0.0, side * (_shoreZ - 0.8)));
        if (pAnchor == null || pAnchor.pt.dy <= horizonY + 2 || pAnchor.depth > 185.0) {
          continue;
        }
        final fogFade = (1.0 - (pAnchor.depth / 185.0)).clamp(0.0, 1.0);
        if (fogFade <= 0.05) continue;

        final seed = ((rx * 0.13).round().abs() + (side > 0 ? 7 : 3));
        final baseCol = theme.shade(palette[seed % palette.length], theme.isNight ? 0.65 : 0.92);
        final colAlpha = (0.20 * profile.mirrorStrength * fogFade * (theme.isNight ? 0.65 : 1.0))
            .clamp(0.02, 0.24);

        // Reflet architectural découpé en 4 tranches horizontales ondulantes (effet miroir d'eau)
        const sliceCount = 4;
        for (int s = 0; s < sliceCount; s++) {
          final frac = (s + 0.5) / sliceCount;
          final zOff = side * (_shoreZ - 1.1 - frac * (3.2 + (seed % 3) * 0.9));
          final rippleDx = math.sin(elapsed * (2.6 + profile.chopAmplitude * 0.9) + i * 1.4 + s * 1.9) *
              (0.30 + frac * 0.55) *
              profile.chopAmplitude;
          final pSlice = project(Vec3(rx + rippleDx, 0.0, zOff));
          if (pSlice == null || pSlice.pt.dy <= horizonY + 2) continue;

          final sw = (pSlice.scale * (2.8 - frac * 0.8)).clamp(5.0, 44.0);
          final sh = (pSlice.scale * (0.28 + frac * 0.14)).clamp(1.2, 6.2);
          _fillPaint.color = baseCol.withOpacity((colAlpha * (1.0 - frac * 0.52)).clamp(0.01, 0.22));
          canvas.drawOval(
            Rect.fromCenter(center: pSlice.pt, width: sw, height: sh),
            _fillPaint,
          );
        }

        // Colonnes lumineuses scintillantes (réverbères, fenêtres, monuments) la nuit et au coucher
        if (theme.lightsOn && seed % 2 == 0) {
          final lampCol = lampPalette[seed % lampPalette.length];
          for (int k = 0; k < 4; k++) {
            final kf = (k + 0.4) / 4.0;
            final zLamp = side * (_shoreZ - 1.2 - kf * 4.6);
            final jitter = math.sin(elapsed * 4.2 + i * 2.1 + k * 1.7) * (0.22 + kf * 0.48);
            final pLamp = project(Vec3(rx + jitter, 0.0, zLamp));
            if (pLamp == null || pLamp.pt.dy <= horizonY + 2) continue;

            final lw = (pLamp.scale * (0.75 + kf * 0.85)).clamp(3.0, 22.0);
            final lh = (pLamp.scale * (0.14 + kf * 0.08)).clamp(1.1, 3.6);
            final lAlpha = ((theme.isNight ? 0.34 : 0.22) * (1.0 - kf * 0.58) * fogFade)
                .clamp(0.02, 0.36);
            _fillPaint.color = lampCol.withOpacity(lAlpha);
            canvas.drawOval(
              Rect.fromCenter(center: pLamp.pt, width: lw, height: lh),
              _fillPaint,
            );
          }
        }
      }
    }
  }

  void _drawShadedWaveFacets(Canvas canvas, double horizonY) {
    final baseX = (camPos.x / 7.5).floor() * 7.5;
    const waveCount = 34;
    final halfSpanZ = _shoreZ - 1.5;

    final troughColor = theme.isNight
        ? const Color(0xFF01060F)
        : Color.lerp(theme.waterDeep, const Color(0xFF020B16), 0.52)!;
    final crestColor = Color.lerp(
      theme.waterShallow,
      theme.isSunset ? theme.sunColor : Colors.white,
      theme.isNight ? 0.26 : 0.48,
    )!;

    for (int i = 0; i < waveCount; i++) {
      final wx = baseX + i * 7.5 + math.sin(elapsed * 1.65 + i * 1.2) * 1.3 * profile.chopAmplitude;
      final wz = -halfSpanZ + (((i * 37 + 13) % 100) / 100.0) * (halfSpanZ * 2.0);
      final wy = math.sin(wx * 0.28 + elapsed * 2.3 + wz * 0.18) * 0.04 * profile.chopAmplitude;

      final pCenter = project(Vec3(wx, wy, wz));
      if (pCenter == null || pCenter.pt.dy <= horizonY + 3 || pCenter.depth > 165.0) {
        continue;
      }
      final fogFade = (1.0 - (pCenter.depth / 165.0)).clamp(0.0, 1.0);
      if (fogFade <= 0.05) continue;

      final facetW = (pCenter.scale * (1.45 + (i % 3) * 0.45)).clamp(6.0, 44.0);
      final facetH = (pCenter.scale * (0.20 + 0.08 * profile.chopAmplitude)).clamp(1.2, 6.4);
      final skew = math.sin(elapsed * 2.1 + i * 0.9) * facetH * 0.45;

      // 1. Face ombrée du creux de vague (donne le relief 3D)
      _fillPaint.color = troughColor.withOpacity((0.20 * fogFade).clamp(0.01, 0.22));
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pCenter.pt.dx, pCenter.pt.dy + facetH * 0.42),
          width: facetW * 1.08,
          height: facetH * 1.05,
        ),
        _fillPaint,
      );

      // 2. Crête lumineuse spéculaire légèrement décalée vers la lumière
      _strokePaint
        ..color = crestColor.withOpacity(((theme.isNight ? 0.14 : 0.24) * fogFade).clamp(0.01, 0.26))
        ..strokeWidth = (pCenter.scale * 0.055).clamp(0.7, 2.0)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(pCenter.pt.dx - facetW * 0.46, pCenter.pt.dy - skew * 0.35),
        Offset(pCenter.pt.dx + facetW * 0.46, pCenter.pt.dy + skew * 0.35),
        _strokePaint,
      );
    }
  }

  void _drawShorelineMeniscus(Canvas canvas, double horizonY) {
    final startX = math.max(-18.0, camPos.x - 10.0);
    final endX = camPos.x + 145.0;
    const segs = 14;
    final stepX = (endX - startX) / segs;

    final foamCol = Color.lerp(
      Colors.white,
      theme.isSunset ? theme.sunColor : const Color(0xFFD8FAFF),
      0.35,
    )!;
    _strokePaint.strokeCap = StrokeCap.round;

    for (final side in const [-1.0, 1.0]) {
      for (int i = 0; i < segs; i++) {
        final x0 = startX + i * stepX;
        final x1 = x0 + stepX * 0.78;
        final lap0 = 0.24 + 0.16 * math.sin(elapsed * 2.8 + x0 * 0.22 + side);
        final lap1 = 0.24 + 0.16 * math.sin(elapsed * 2.8 + x1 * 0.22 + side);
        final p0 = project(Vec3(x0, 0.01, side * (_shoreZ - lap0)));
        final p1 = project(Vec3(x1, 0.01, side * (_shoreZ - lap1)));
        if (p0 == null || p1 == null) continue;
        if (p0.pt.dy <= horizonY + 2 && p1.pt.dy <= horizonY + 2) continue;

        final avgDepth = (p0.depth + p1.depth) * 0.5;
        final fogFade = (1.0 - (avgDepth / 145.0)).clamp(0.0, 1.0);
        if (fogFade <= 0.06) continue;

        _strokePaint
          ..color = foamCol.withOpacity(((theme.isNight ? 0.12 : 0.26) * fogFade).clamp(0.01, 0.28))
          ..strokeWidth = (p0.scale * 0.08).clamp(0.8, 2.6);
        canvas.drawLine(p0.pt, p1.pt, _strokePaint);
      }
    }
  }

  void _drawUltraSunPath(
    Canvas canvas,
    Size size,
    double horizonY,
    double waterH,
    Proj3D sunProj,
  ) {
    final sunX = sunProj.pt.dx.clamp(size.width * 0.05, size.width * 0.95);

    // 1. Voile spéculaire doux dans l'axe du soleil / de la lune
    final pathRect = Rect.fromLTWH(
      sunX - size.width * 0.16,
      horizonY,
      size.width * 0.32,
      waterH * 0.76,
    );
    _fillPaint.shader = RadialGradient(
      center: const Alignment(0.0, -0.88),
      radius: 0.92,
      colors: [
        theme.sunColor.withOpacity(theme.isNight ? 0.14 : (theme.isSunset ? 0.28 : 0.18)),
        theme.sunColor.withOpacity(0.0),
      ],
    ).createShader(pathRect);
    canvas.drawRect(pathRect, _fillPaint);
    _fillPaint.shader = null;

    // 2. Scintillements d'eau fins et dynamiques (double couche cœur blanc + halo solaire)
    const glintRows = 26;
    for (int i = 0; i < glintRows; i++) {
      final t = (i + 0.5) / glintRows;
      final perspectiveT = t * t;
      final gy = horizonY + 3.0 + perspectiveT * (waterH * 0.78);
      final spread = (7.0 + perspectiveT * 30.0) * profile.chopAmplitude;
      final jitter = math.sin(elapsed * 3.4 + i * 2.17) * spread;
      final gw = (12.0 + perspectiveT * 62.0) * (0.68 + 0.32 * math.sin(elapsed * 4.5 + i * 1.4));
      final gh = (1.1 + perspectiveT * 2.5).clamp(1.1, 3.8);
      final alpha = ((theme.isNight ? 0.18 : 0.30) * (1.0 - perspectiveT * 0.52)).clamp(0.04, 0.32);

      _fillPaint.color = theme.sunColor.withOpacity(alpha);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(sunX + jitter, gy), width: gw, height: gh),
        _fillPaint,
      );

      // Cœur brillant sur les crêtes principales
      if (i % 2 == 0) {
        _fillPaint.color = Colors.white.withOpacity((alpha * 0.72).clamp(0.02, 0.28));
        canvas.drawOval(
          Rect.fromCenter(center: Offset(sunX + jitter * 0.85, gy), width: gw * 0.42, height: gh * 0.60),
          _fillPaint,
        );
      }
    }
  }
}
