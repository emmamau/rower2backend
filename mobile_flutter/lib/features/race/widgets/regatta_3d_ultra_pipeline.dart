import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/regatta_preferences.dart';
import 'regatta_3d_scenery_renderer.dart';
import 'regatta_3d_water_ultra_renderer.dart';

/// Cascade d'ombres ciblée (CSM à 2 cascades max) active uniquement en mode ULTRA.
/// - Cascade 0 (`near`): haute précision sur le kayak du joueur et les adversaires immédiats (<= 38 m).
/// - Cascade 1 (`mid`): ombre simplifiée légère sur les concurrents intermédiaires (38..95 m).
/// - `none`: au-delà de 95 m ou hors mode ULTRA (aucune ombre dynamique).
enum UltraShadowCascade {
  near,
  mid,
  none,
}

/// Résolution de la cascade d'ombre CSM (max 2 cascades) selon la distance caméra.
UltraShadowCascade resolveUltraShadowCascade({
  required double depthM,
  required bool isUltraActive,
  required double drsScale,
}) {
  if (!isUltraActive) return UltraShadowCascade.none;
  final nearMax = 38.0 * drsScale.clamp(0.70, 1.0);
  final midMax = 95.0 * drsScale.clamp(0.75, 1.0);
  if (depthM <= nearMax) return UltraShadowCascade.near;
  if (depthM <= midMax) return UltraShadowCascade.mid;
  return UltraShadowCascade.none;
}

/// Résolution explicite des 3 niveaux de LOD manuels (0 = proche détaillé, 1 = moyen, 2 = lointain)
/// pour les kayaks adverses et les éléments du décor urbain 3D.
int resolveManualLod3D({
  required double depthM,
  required Regatta3DQuality quality,
  bool isPlayerBoat = false,
  double drsScale = 1.0,
}) {
  if (isPlayerBoat) return 0;
  final double lod0Max;
  final double lod1Max;
  switch (quality) {
    case Regatta3DQuality.eco:
      lod0Max = 24.0;
      lod1Max = 65.0;
      break;
    case Regatta3DQuality.balanced:
      lod0Max = 34.0;
      lod1Max = 88.0;
      break;
    case Regatta3DQuality.ultra:
      final scale = drsScale.clamp(0.70, 1.0);
      lod0Max = 44.0 * scale;
      lod1Max = 105.0 * scale;
      break;
  }
  if (depthM <= lod0Max) return 0;
  if (depthM <= lod1Max) return 1;
  return 2;
}

/// Culling strict du frustum caméra (profondeur + marges écran) évitant toute projection
/// ou soumission GPU inutile hors champ.
class FrustumCuller3D {
  final double viewportWidth;
  final double viewportHeight;
  final double nearPlaneM;
  final double farPlaneM;

  const FrustumCuller3D({
    required this.viewportWidth,
    required this.viewportHeight,
    this.nearPlaneM = 0.35,
    this.farPlaneM = 250.0,
  });

  bool isProjectedVisible(Proj3D? proj, {double marginPx = 48.0}) {
    if (proj == null) return false;
    if (proj.depth < nearPlaneM || proj.depth > farPlaneM) return false;
    if (proj.pt.dx < -marginPx || proj.pt.dx > viewportWidth + marginPx) {
      return false;
    }
    if (proj.pt.dy < -marginPx || proj.pt.dy > viewportHeight + marginPx) {
      return false;
    }
    return true;
  }
}

/// Brouillard exponentiel en altitude (Height Fog) sans ray marching volumétrique.
/// Renforce la brume au ras de l'eau (`y = 0`) tout en laissant émerger les sommets
/// des monuments (Tour Eiffel, Big Ben, gratte-ciels).
Color applyExponentialHeightFog({
  required Color baseColor,
  required Color fogColor,
  required double depthM,
  required double heightY,
  required bool isNight,
  double startDepthM = 26.0,
  double maxFog = 0.80,
}) {
  if (depthM <= startDepthM) return baseColor;
  final dist = depthM - startDepthM;
  final baseDensity = isNight ? 0.0110 : 0.0082;
  // Atténuation exponentielle selon l'altitude : brume plus dense au ras de l'eau (y <= 1m)
  final heightFactor = math.exp(-math.max(0.0, heightY) * 0.095);
  final fogAmount = (1.0 - math.exp(-dist * baseDensity * heightFactor))
      .clamp(0.0, maxFog);
  if (fogAmount <= 0.005) return baseColor;
  return Color.lerp(baseColor, fogColor, fogAmount) ?? baseColor;
}

/// Modèle PBR Mobile simplifié (Mobile BRDF / Cook-Torrance allégé avec Baked AO)
/// pour les kayaks, pagaies et monuments en mode ULTRA (zéro GI / zéro SSAO temps réel).
class MobilePbrBrdf {
  /// Calcule l'éclairage PBR mobile (diffus Lambert + spéculaire GGX simplifié + Fresnel Schlick + Baked AO).
  static Color shadeSurface({
    required Color albedo,
    required Vec3 normal,
    required Vec3 viewDir,
    required LightingTheme3D theme,
    double roughness = 0.35,
    double metallic = 0.08,
    double bakedAo = 1.0,
  }) {
    final n = normal.normalized();
    final v = viewDir.normalized();
    final l = theme.sunDir.normalized();
    final h = (l + v).normalized();

    final ndotl = math.max(0.0, n.dot(l));
    final ndotv = math.max(0.05, n.dot(v));
    final ndoth = math.max(0.0, n.dot(h));
    final vdoth = math.max(0.0, v.dot(h));

    // Light Probe hémisphérique (ciel/eau) + Baked AO intégré
    final hemiT = ((n.y + 1.0) * 0.5).clamp(0.0, 1.0);
    final ambientSky = Color.lerp(theme.waterDeep, theme.skyHorizon, hemiT)!;
    final ao = bakedAo.clamp(0.35, 1.0);
    final ambientEnergy = (theme.isNight ? 0.42 : 0.54) * ao * theme.lightFactor;

    // Mobile GGX normal distribution (allégé) + Schlick Fresnel
    final alpha = (roughness * roughness).clamp(0.04, 1.0);
    final alpha2 = alpha * alpha;
    final denom = (ndoth * ndoth * (alpha2 - 1.0) + 1.0);
    final ggxD = alpha2 / (math.pi * denom * denom + 1e-4);

    final f0 = 0.04 + (0.72 * metallic);
    final oneMinus = 1.0 - vdoth;
    final fresnel = f0 + (1.0 - f0) * (oneMinus * oneMinus * oneMinus * oneMinus * oneMinus);

    // Visibilité simplifiée mobile (évite les racines carrées Smith coûteuses)
    final specEnergy = ((ggxD * fresnel * ndotl) / (4.0 * ndotv + 0.15))
        .clamp(0.0, theme.isNight ? 0.45 : 0.72);
    final diffEnergy = ndotl * (1.0 - metallic * 0.65) * 0.68 * theme.lightFactor * ao;

    final baseR = albedo.red / 255.0;
    final baseG = albedo.green / 255.0;
    final baseB = albedo.blue / 255.0;
    final ambR = ambientSky.red / 255.0;
    final ambG = ambientSky.green / 255.0;
    final ambB = ambientSky.blue / 255.0;
    final sunR = theme.sunColor.red / 255.0;
    final sunG = theme.sunColor.green / 255.0;
    final sunB = theme.sunColor.blue / 255.0;

    final outR = (baseR * (ambientEnergy * (0.65 + 0.35 * ambR) + diffEnergy * sunR) +
            sunR * specEnergy)
        .clamp(0.0, 1.0);
    final outG = (baseG * (ambientEnergy * (0.65 + 0.35 * ambG) + diffEnergy * sunG) +
            sunG * specEnergy)
        .clamp(0.0, 1.0);
    final outB = (baseB * (ambientEnergy * (0.65 + 0.35 * ambB) + diffEnergy * sunB) +
            sunB * specEnergy)
        .clamp(0.0, 1.0);

    return Color.fromARGB(
      albedo.alpha,
      (outR * 255.0).round().clamp(0, 255),
      (outG * 255.0).round().clamp(0, 255),
      (outB * 255.0).round().clamp(0, 255),
    );
  }
}

/// Contrôleur de Dynamic Resolution Scaling (DRS) + garde-fou thermique strictement dédié au mode ULTRA.
/// - Descend la résolution interne si le framerate passe durablement sous 55 FPS (`frameMs > 18.18 ms`).
/// - Remonte progressivement au-dessus de 58 FPS (`frameMs < 17.24 ms`) avec hystérésis anti-oscillation.
class Ultra3DDrsController {
  static const double minScale = 0.68;
  static const double maxScale = 1.00;
  static const double targetDownFps = 55.0;
  static const double targetUpFps = 58.0;

  double _resolutionScale = 1.0;
  double _smoothedFps = 60.0;
  double _lowFpsAccumSec = 0.0;
  double _highFpsAccumSec = 0.0;

  double get resolutionScale => _resolutionScale;
  double get smoothedFps => _smoothedFps;

  /// Budget maximal d'overdraw transparent (éclaboussures / ondes) ajusté dynamiquement.
  int get maxSplashDropsPerStroke =>
      _resolutionScale >= 0.90 ? 5 : (_resolutionScale >= 0.78 ? 3 : 2);

  bool get allowSecondaryFoamPass => _resolutionScale >= 0.76;

  void reset() {
    _resolutionScale = 1.0;
    _smoothedFps = 60.0;
    _lowFpsAccumSec = 0.0;
    _highFpsAccumSec = 0.0;
  }

  /// Met à jour la télémétrie FPS et ajuste `resolutionScale` avec hystérésis 55 / 58 FPS.
  void update({required double dtRawSec, required bool isUltraActive}) {
    if (!isUltraActive) {
      if (_resolutionScale != 1.0) {
        reset();
      }
      return;
    }
    final safeDt = dtRawSec.clamp(0.004, 0.12);
    final instantFps = (1.0 / safeDt).clamp(10.0, 120.0);
    final alpha = 1.0 - math.exp(-2.8 * safeDt);
    _smoothedFps += (instantFps - _smoothedFps) * alpha;

    if (_smoothedFps < targetDownFps && instantFps < targetDownFps) {
      _highFpsAccumSec = 0.0;
      _lowFpsAccumSec += safeDt;
      if (_lowFpsAccumSec >= 0.55) {
        _lowFpsAccumSec = 0.0;
        _resolutionScale = (_resolutionScale - 0.08).clamp(minScale, maxScale);
      }
    } else if (_smoothedFps >= targetUpFps) {
      _lowFpsAccumSec = 0.0;
      _highFpsAccumSec += safeDt;
      if (_highFpsAccumSec >= 1.80) {
        _highFpsAccumSec = 0.0;
        _resolutionScale = (_resolutionScale + 0.05).clamp(minScale, maxScale);
      }
    } else {
      // Zone neutre [55..58 FPS] : stabilité thermique sans oscillation
      _lowFpsAccumSec = math.max(0.0, _lowFpsAccumSec - safeDt * 0.5);
      _highFpsAccumSec = math.max(0.0, _highFpsAccumSec - safeDt * 0.5);
    }
  }
}

/// Gestionnaire paresseux (lazy) des ressources GPU ULTRA (`FragmentProgram` GLSL).
/// - Ne charge ni ne compile RIEN tant que le profil graphique n'est pas `Regatta3DQuality.ultra`.
/// - Libère immédiatement les références mémoire dès que l'utilisateur quitte le mode ULTRA ou ferme la vue.
class Ultra3DResourceController {
  static const String waterShaderAsset = 'shaders/water_ultra.frag';
  static const String pbrShaderAsset = 'shaders/pbr_mobile_ultra.frag';

  ui.FragmentProgram? _waterProgram;
  ui.FragmentShader? _waterShader;
  ui.FragmentProgram? _pbrProgram;
  ui.FragmentShader? _pbrShader;
  bool _isLoading = false;
  bool _loadFailed = false;
  bool _active = false;

  bool get isShaderReady => _active && _waterProgram != null;
  bool get isPbrShaderReady => _active && _pbrProgram != null;
  bool get isLoaded => _waterProgram != null || _pbrProgram != null;
  bool get isActive => _active;

  /// Synchronise le cycle de vie des ressources GPU selon la qualité active.
  /// Retourne `true` si un changement d'état a eu lieu.
  bool syncQuality(
    Regatta3DQuality quality, {
    VoidCallback? onReady,
  }) {
    final wantsUltra = quality == Regatta3DQuality.ultra;
    if (!wantsUltra) {
      if (_active || _waterProgram != null || _isLoading) {
        release();
        return true;
      }
      return false;
    }

    _active = true;
    if (_waterProgram != null || _isLoading || _loadFailed) {
      return false;
    }

    _isLoading = true;
    Future.wait<ui.FragmentProgram?>([
      ui.FragmentProgram.fromAsset(waterShaderAsset).then<ui.FragmentProgram?>((p) => p).catchError((_) => null),
      ui.FragmentProgram.fromAsset(pbrShaderAsset).then<ui.FragmentProgram?>((p) => p).catchError((_) => null),
    ]).then((programs) {
      _isLoading = false;
      if (!_active) {
        // L'utilisateur a quitté le mode ULTRA pendant le chargement : libération immédiate
        return;
      }
      _waterProgram = programs[0];
      _pbrProgram = programs[1];
      if (_waterProgram == null && _pbrProgram == null) {
        _loadFailed = true;
        return;
      }
      onReady?.call();
    }).catchError((_) {
      _isLoading = false;
      _loadFailed = true;
    });
    return true;
  }

  /// Libère explicitement les ressources GPU ULTRA et réinitialise le drapeau d'état.
  void release() {
    _active = false;
    _isLoading = false;
    try {
      _waterShader?.dispose();
    } catch (_) {}
    try {
      _pbrShader?.dispose();
    } catch (_) {}
    _waterShader = null;
    _waterProgram = null;
    _pbrShader = null;
    _pbrProgram = null;
  }

  /// Met à jour et retourne le `FragmentShader` GPU d'eau ULTRA réutilisé (zéro allocation par frame).
  /// Retourne `null` si le shader n'est pas encore prêt (déclenche le fallback procédural propre).
  ui.FragmentShader? buildWaterShader({
    required Size size,
    required double horizonY,
    required double elapsed,
    required Vec3 camPos,
    required Proj3D? sunProj,
    required LightingTheme3D theme,
    required WaterOpticalProfile3D profile,
    required double drsScale,
  }) {
    final program = _waterProgram;
    if (!_active || program == null) return null;

    final shader = _waterShader ??= program.fragmentShader();
    final sunNormX = sunProj != null
        ? (sunProj.pt.dx / math.max(1.0, size.width)).clamp(0.05, 0.95)
        : 0.5;
    final cityRefl = profile.reflectionPalette.isNotEmpty
        ? profile.reflectionPalette.first
        : theme.skyHorizon;

    int idx = 0;
    shader.setFloat(idx++, size.width);
    shader.setFloat(idx++, size.height);
    shader.setFloat(idx++, horizonY);
    shader.setFloat(idx++, elapsed);
    shader.setFloat(idx++, camPos.x);
    shader.setFloat(idx++, camPos.z);
    shader.setFloat(idx++, sunNormX);
    shader.setFloat(idx++, profile.clarity);
    shader.setFloat(idx++, profile.chopAmplitude);
    shader.setFloat(idx++, profile.mirrorStrength);
    shader.setFloat(idx++, theme.isNight ? 1.0 : 0.0);
    shader.setFloat(idx++, drsScale.clamp(0.68, 1.0));

    // Couleurs normalisées [0..1] pour calcul mediump GPU
    void setRgb(Color c) {
      shader.setFloat(idx++, c.red / 255.0);
      shader.setFloat(idx++, c.green / 255.0);
      shader.setFloat(idx++, c.blue / 255.0);
    }

    setRgb(profile.bedShallowColor);
    setRgb(profile.bedDeepColor);
    setRgb(theme.skyHorizon);
    setRgb(theme.skyTop);
    setRgb(theme.sunColor);
    setRgb(theme.fogColor);
    setRgb(cityRefl);

    return shader;
  }

  /// Met à jour et retourne le `FragmentShader` GPU PBR mobile (`mediump`) pour coques/monuments.
  /// Retourne `null` si le shader n'est pas actif/prêt (fallback sur `MobilePbrBrdf.shadeSurface`).
  ui.FragmentShader? buildPbrMaterialShader({
    required Color albedo,
    required Rect bounds,
    required LightingTheme3D theme,
    required double depthM,
    double heightY = 0.25,
    double roughness = 0.28,
    double metallic = 0.14,
    double bakedAo = 0.92,
    Vec3 viewDir = const Vec3(-0.78, 0.42, 0.22),
  }) {
    final program = _pbrProgram;
    if (!_active || program == null) return null;

    final shader = _pbrShader ??= program.fragmentShader();
    final sun = theme.sunDir.normalized();
    final view = viewDir.normalized();

    int idx = 0;
    void setRgb(Color c) {
      shader.setFloat(idx++, c.red / 255.0);
      shader.setFloat(idx++, c.green / 255.0);
      shader.setFloat(idx++, c.blue / 255.0);
    }

    setRgb(albedo);
    shader.setFloat(idx++, roughness);
    shader.setFloat(idx++, metallic);
    shader.setFloat(idx++, bakedAo);
    shader.setFloat(idx++, sun.x);
    shader.setFloat(idx++, sun.y);
    shader.setFloat(idx++, sun.z);
    shader.setFloat(idx++, view.x);
    shader.setFloat(idx++, view.y);
    shader.setFloat(idx++, view.z);
    setRgb(theme.sunColor);
    setRgb(theme.skyHorizon);
    setRgb(theme.waterDeep);
    setRgb(theme.fogColor);
    shader.setFloat(idx++, depthM);
    shader.setFloat(idx++, heightY);
    shader.setFloat(idx++, theme.lightFactor);
    shader.setFloat(idx++, theme.isNight ? 1.0 : 0.0);
    shader.setFloat(idx++, bounds.left);
    shader.setFloat(idx++, bounds.top);
    shader.setFloat(idx++, bounds.width);
    shader.setFloat(idx++, bounds.height);

    return shader;
  }
}

/// Utilitaire de batching / GPU Instancing léger via `Canvas.drawVertices` (un seul draw call
/// pour tous les éléments répétitifs visibles : bouées de couloir, lampadaires, spectateurs).
class Ultra3DInstancedBatcher {
  final List<double> _positions = <double>[];
  final List<int> _colors = <int>[];
  final Paint _batchPaint = Paint()..isAntiAlias = true;

  bool get isEmpty => _positions.isEmpty;

  void clear() {
    _positions.clear();
    _colors.clear();
  }

  /// Ajoute un losange / disque 4-triangles (ou quad 2-triangles) instancié dans le buffer GPU.
  void addQuad({
    required Offset center,
    required double halfW,
    required double halfH,
    required Color color,
  }) {
    final x0 = center.dx - halfW;
    final x1 = center.dx + halfW;
    final y0 = center.dy - halfH;
    final y1 = center.dy + halfH;
    final argb = color.value;

    // Triangle 1
    _positions.addAll([x0, y0, x1, y0, x1, y1]);
    // Triangle 2
    _positions.addAll([x0, y0, x1, y1, x0, y1]);
    for (int i = 0; i < 6; i++) {
      _colors.add(argb);
    }
  }

  /// Soumet l'ensemble des instances en un seul appel GPU `drawVertices`.
  void flush(Canvas canvas) {
    if (_positions.isEmpty) return;
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.fromList(_positions),
      colors: Int32List.fromList(_colors),
    );
    canvas.drawVertices(vertices, ui.BlendMode.srcOver, _batchPaint);
    clear();
  }
}
