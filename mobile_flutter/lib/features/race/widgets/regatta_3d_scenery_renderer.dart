import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/regatta_preferences.dart';
import 'regatta_3d_ultra_details.dart';

part 'regatta_3d_monuments_ultra.dart';

class Vec3 {
  final double x;
  final double y;
  final double z;
  const Vec3(this.x, this.y, this.z);

  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double s) => Vec3(x * s, y * s, z * s);

  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  Vec3 cross(Vec3 o) => Vec3(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
      );

  double get length => math.sqrt(x * x + y * y + z * z);

  Vec3 normalized() {
    final len = length;
    if (len < 1e-6) return const Vec3(1, 0, 0);
    return Vec3(x / len, y / len, z / len);
  }
}

class Proj3D {
  final Offset pt;
  final double depth;
  final double scale;
  const Proj3D(this.pt, this.depth, this.scale);
}

class RenderItem3D {
  final double depth;
  final void Function(Canvas canvas) draw;
  const RenderItem3D(this.depth, this.draw);
}

class LightingTheme3D {
  final Color skyTop;
  final Color skyMid;
  final Color skyHorizon;
  final Color fogColor;
  final Color sunColor;
  final Vec3 sunDir;
  final Color waterDeep;
  final Color waterShallow;
  final Color mountainColor;
  final Color treeDark;
  final Color treeLight;
  final bool isNight;
  final bool isSunset;
  final double lightFactor; // 1.0 day, 0.85 morning, 0.64 sunset, 0.34 night
  final double fogMax;

  const LightingTheme3D({
    required this.skyTop,
    required this.skyMid,
    required this.skyHorizon,
    required this.fogColor,
    required this.sunColor,
    required this.sunDir,
    required this.waterDeep,
    required this.waterShallow,
    required this.mountainColor,
    required this.treeDark,
    required this.treeLight,
    required this.isNight,
    required this.isSunset,
    required this.lightFactor,
    this.fogMax = 0.72,
  });

  bool get lightsOn => isNight || isSunset;

  Color shade(Color c, [double boost = 1.0]) {
    final f = (lightFactor * boost).clamp(0.16, 1.18);
    return Color.fromARGB(
      c.alpha,
      (c.red * f).round().clamp(0, 255),
      (c.green * f).round().clamp(0, 255),
      (c.blue * f).round().clamp(0, 255),
    );
  }

  /// Éclairage directionnel hémisphérique (soleil + ciel) avec teinte chaude/froide
  /// pour créer un vrai contraste entre faces éclairées et faces ombragées.
  Color faceShade(Color base, Vec3 normal, [double boost = 1.0]) {
    final n = normal.normalized();
    final sunDot = n.dot(sunDir).clamp(-1.0, 1.0);
    final diffuse = math.max(0.0, sunDot);
    final skyAmbient = 0.50 + 0.16 * ((n.y + 1.0) * 0.5);
    final dirFactor = (skyAmbient + diffuse * 0.68) * boost;
    Color lit = shade(base, dirFactor);

    if (!isNight) {
      if (diffuse > 0.25) {
        final warmT = ((diffuse - 0.25) * 0.16).clamp(0.0, 0.14);
        lit = Color.lerp(lit, sunColor, warmT) ?? lit;
      } else if (sunDot < 0.0) {
        final coolT = ((-sunDot) * 0.18).clamp(0.0, 0.16);
        lit = Color.lerp(lit, skyTop, coolT) ?? lit;
      }
    }
    return lit;
  }

  /// Brume atmosphérique progressive selon la profondeur caméra (mètres).
  Color applyFog(Color c, double depth, {double start = 62.0, double end = 248.0, double? maxFog}) {
    if (depth <= start) return c;
    final t = ((depth - start) / (end - start)).clamp(0.0, 1.0);
    final smooth = t * t * (3.0 - 2.0 * t);
    final factor = smooth * (maxFog ?? fogMax);
    if (factor <= 0.005) return c;
    return Color.lerp(c, fogColor, factor) ?? c;
  }

  static LightingTheme3D lerp(LightingTheme3D a, LightingTheme3D b, double t) {
    final k = t.clamp(0.0, 1.0);
    final dir = Vec3(
      a.sunDir.x + (b.sunDir.x - a.sunDir.x) * k,
      a.sunDir.y + (b.sunDir.y - a.sunDir.y) * k,
      a.sunDir.z + (b.sunDir.z - a.sunDir.z) * k,
    ).normalized();
    final lf = a.lightFactor + (b.lightFactor - a.lightFactor) * k;
    return LightingTheme3D(
      skyTop: Color.lerp(a.skyTop, b.skyTop, k)!,
      skyMid: Color.lerp(a.skyMid, b.skyMid, k)!,
      skyHorizon: Color.lerp(a.skyHorizon, b.skyHorizon, k)!,
      fogColor: Color.lerp(a.fogColor, b.fogColor, k)!,
      sunColor: Color.lerp(a.sunColor, b.sunColor, k)!,
      sunDir: dir,
      waterDeep: Color.lerp(a.waterDeep, b.waterDeep, k)!,
      waterShallow: Color.lerp(a.waterShallow, b.waterShallow, k)!,
      mountainColor: Color.lerp(a.mountainColor, b.mountainColor, k)!,
      treeDark: Color.lerp(a.treeDark, b.treeDark, k)!,
      treeLight: Color.lerp(a.treeLight, b.treeLight, k)!,
      isNight: k < 0.5 ? a.isNight : b.isNight,
      isSunset: k < 0.5 ? a.isSunset : b.isSunset,
      lightFactor: lf,
      fogMax: a.fogMax + (b.fogMax - a.fogMax) * k,
    );
  }

  factory LightingTheme3D.from(
    Regatta3DLighting lighting,
    Regatta3DScenery scenery, {
    DateTime? now,
  }) {
    if (lighting == Regatta3DLighting.auto) {
      final dt = now ?? DateTime.now();
      final hour = dt.hour + dt.minute / 60.0 + dt.second / 3600.0;
      if (hour < 5.5 || hour >= 21.5) {
        return LightingTheme3D._preset(Regatta3DLighting.night, scenery);
      } else if (hour < 8.0) {
        final t = (hour - 5.5) / 2.5;
        return LightingTheme3D.lerp(
          LightingTheme3D._preset(Regatta3DLighting.night, scenery),
          LightingTheme3D._preset(Regatta3DLighting.morning, scenery),
          t,
        );
      } else if (hour < 11.0) {
        final t = (hour - 8.0) / 3.0;
        return LightingTheme3D.lerp(
          LightingTheme3D._preset(Regatta3DLighting.morning, scenery),
          LightingTheme3D._preset(Regatta3DLighting.day, scenery),
          t,
        );
      } else if (hour < 17.0) {
        return LightingTheme3D._preset(Regatta3DLighting.day, scenery);
      } else if (hour < 20.0) {
        final t = (hour - 17.0) / 3.0;
        return LightingTheme3D.lerp(
          LightingTheme3D._preset(Regatta3DLighting.day, scenery),
          LightingTheme3D._preset(Regatta3DLighting.sunset, scenery),
          t,
        );
      } else {
        final t = (hour - 20.0) / 1.5;
        return LightingTheme3D.lerp(
          LightingTheme3D._preset(Regatta3DLighting.sunset, scenery),
          LightingTheme3D._preset(Regatta3DLighting.night, scenery),
          t,
        );
      }
    }
    return LightingTheme3D._preset(lighting, scenery);
  }

  factory LightingTheme3D._preset(
    Regatta3DLighting lighting,
    Regatta3DScenery scenery,
  ) {
    // Base lighting palette
    late Color skyTop;
    late Color skyHorizon;
    late Color sunColor;
    late Vec3 sunDir;
    late Color waterDeep;
    late Color waterShallow;
    late Color mountainColor;
    late Color treeDark;
    late Color treeLight;
    bool isNight = false;
    bool isSunset = false;
    double lightFactor = 1.0;

    switch (lighting) {
      case Regatta3DLighting.morning:
        skyTop = const Color(0xFF1B4B7A);
        skyHorizon = const Color(0xFFFFCFA0);
        sunColor = const Color(0xFFFFD59E);
        sunDir = const Vec3(0.65, 0.24, 0.72).normalized();
        waterDeep = const Color(0xFF072C44);
        waterShallow = const Color(0xFF17627A);
        mountainColor = const Color(0xFF3E4C63);
        treeDark = const Color(0xFF1A3A2A);
        treeLight = const Color(0xFF2E6342);
        lightFactor = 0.85;
        break;
      case Regatta3DLighting.sunset:
        skyTop = const Color(0xFF1C1438);
        skyHorizon = const Color(0xFFFF7B54);
        sunColor = const Color(0xFFFF8C42);
        sunDir = const Vec3(0.75, 0.14, -0.64).normalized();
        waterDeep = const Color(0xFF091A30);
        waterShallow = const Color(0xFF264863);
        mountainColor = const Color(0xFF2D223D);
        treeDark = const Color(0xFF152421);
        treeLight = const Color(0xFF274036);
        isSunset = true;
        lightFactor = 0.64;
        break;
      case Regatta3DLighting.night:
        skyTop = const Color(0xFF030714);
        skyHorizon = const Color(0xFF10203E);
        sunColor = const Color(0xFFE6EEFF);
        sunDir = const Vec3(0.60, 0.44, -0.58).normalized();
        waterDeep = const Color(0xFF030B18);
        waterShallow = const Color(0xFF0A1F38);
        mountainColor = const Color(0xFF0D172B);
        treeDark = const Color(0xFF091A14);
        treeLight = const Color(0xFF122B20);
        isNight = true;
        lightFactor = 0.34;
        break;
      case Regatta3DLighting.auto:
      case Regatta3DLighting.day:
        skyTop = const Color(0xFF0F5EA8);
        skyHorizon = const Color(0xFF9BD4F5);
        sunColor = const Color(0xFFFFF8E7);
        sunDir = const Vec3(0.55, 0.65, 0.52).normalized();
        waterDeep = const Color(0xFF053352);
        waterShallow = const Color(0xFF0E7490);
        mountainColor = const Color(0xFF476985);
        treeDark = const Color(0xFF164A2B);
        treeLight = const Color(0xFF287344);
        lightFactor = 1.0;
        break;
    }

    // Subtle city-specific water & atmosphere character
    switch (scenery) {
      case Regatta3DScenery.nature:
        break;
      case Regatta3DScenery.paris:
        if (lighting == Regatta3DLighting.day) {
          waterDeep = const Color(0xFF0D354A);
          waterShallow = const Color(0xFF23667A);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF1A2542);
        }
        break;
      case Regatta3DScenery.newYork:
        if (lighting == Regatta3DLighting.day) {
          waterDeep = const Color(0xFF0A273D);
          waterShallow = const Color(0xFF1D526B);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF182747);
        }
        break;
      case Regatta3DScenery.venice:
        if (lighting == Regatta3DLighting.day) {
          waterDeep = const Color(0xFF063B3D);
          waterShallow = const Color(0xFF147A74);
        } else if (lighting == Regatta3DLighting.morning) {
          waterShallow = const Color(0xFF1E6E6B);
        }
        break;
      case Regatta3DScenery.cairo:
        if (lighting == Regatta3DLighting.day) {
          skyTop = const Color(0xFF1465B3);
          skyHorizon = const Color(0xFFF2D6A7);
          waterDeep = const Color(0xFF0B3A42);
          waterShallow = const Color(0xFF1C7578);
        } else if (lighting == Regatta3DLighting.morning) {
          skyHorizon = const Color(0xFFFFD8A3);
        } else if (lighting == Regatta3DLighting.sunset) {
          skyHorizon = const Color(0xFFFF6D3B);
        }
        break;
      case Regatta3DScenery.london:
        if (lighting == Regatta3DLighting.day) {
          skyTop = const Color(0xFF285580);
          skyHorizon = const Color(0xFFC5D6E6);
          waterDeep = const Color(0xFF0B2536);
          waterShallow = const Color(0xFF1B4B5E);
        } else if (lighting == Regatta3DLighting.morning) {
          skyHorizon = const Color(0xFFE6C8B0);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF162238);
        }
        break;
      case Regatta3DScenery.istanbul:
        if (lighting == Regatta3DLighting.day) {
          skyTop = const Color(0xFF0F5C9E);
          skyHorizon = const Color(0xFFBFE2F2);
          waterDeep = const Color(0xFF062E47);
          waterShallow = const Color(0xFF126E82);
        } else if (lighting == Regatta3DLighting.sunset) {
          skyTop = const Color(0xFF241338);
          skyHorizon = const Color(0xFFFF6B4A);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF1D2040);
        }
        break;
      case Regatta3DScenery.budapest:
        // Ambiance dorée / fin d'après-midi sur le Danube
        if (lighting == Regatta3DLighting.day) {
          skyTop = const Color(0xFF26538A);
          skyHorizon = const Color(0xFFFFCF8B);
          sunColor = const Color(0xFFFFD17A);
          sunDir = const Vec3(0.72, 0.24, -0.58).normalized();
          waterDeep = const Color(0xFF0C2E45);
          waterShallow = const Color(0xFF296678);
        } else if (lighting == Regatta3DLighting.morning) {
          skyHorizon = const Color(0xFFFFD8A6);
          sunColor = const Color(0xFFFFD28A);
        } else if (lighting == Regatta3DLighting.sunset) {
          skyTop = const Color(0xFF2B1840);
          skyHorizon = const Color(0xFFFF934F);
          sunColor = const Color(0xFFFFAE52);
          waterDeep = const Color(0xFF14213A);
          waterShallow = const Color(0xFF3E526B);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF212442);
        }
        break;
      case Regatta3DScenery.phnomPenh:
        // Ambiance tropicale chaude et légèrement brumeuse sur le Mékong
        if (lighting == Regatta3DLighting.day) {
          skyTop = const Color(0xFF2E6F9E);
          skyHorizon = const Color(0xFFF3DCB4);
          sunColor = const Color(0xFFFFE1A8);
          waterDeep = const Color(0xFF1E433B);
          waterShallow = const Color(0xFF3A6E5C);
          treeDark = const Color(0xFF144224);
          treeLight = const Color(0xFF2E7A3E);
        } else if (lighting == Regatta3DLighting.morning) {
          skyHorizon = const Color(0xFFFCE0B6);
          waterDeep = const Color(0xFF1A3C38);
          waterShallow = const Color(0xFF356456);
        } else if (lighting == Regatta3DLighting.sunset) {
          skyTop = const Color(0xFF351D3D);
          skyHorizon = const Color(0xFFFF8F5A);
          waterDeep = const Color(0xFF1E2D36);
          waterShallow = const Color(0xFF475752);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF1C2B36);
        }
        break;
      case Regatta3DScenery.delft:
        // Lumière claire du Nord le jour, fin d'après-midi chaleureuse au coucher
        if (lighting == Regatta3DLighting.day) {
          skyTop = const Color(0xFF2B679E);
          skyHorizon = const Color(0xFFD9EBF5);
          sunColor = const Color(0xFFFFF4DC);
          sunDir = const Vec3(0.62, 0.52, 0.58).normalized();
          waterDeep = const Color(0xFF0A323D);
          waterShallow = const Color(0xFF1F636E);
          mountainColor = const Color(0xFF4F6B7A);
          treeDark = const Color(0xFF1A4A28);
          treeLight = const Color(0xFF337A42);
        } else if (lighting == Regatta3DLighting.morning) {
          skyHorizon = const Color(0xFFF7DFC2);
          waterDeep = const Color(0xFF0B303C);
          waterShallow = const Color(0xFF225C68);
        } else if (lighting == Regatta3DLighting.sunset) {
          skyTop = const Color(0xFF271B3E);
          skyHorizon = const Color(0xFFFF965E);
          sunColor = const Color(0xFFFFBA6B);
          waterDeep = const Color(0xFF0D2236);
          waterShallow = const Color(0xFF2C4D63);
        } else if (lighting == Regatta3DLighting.night) {
          skyHorizon = const Color(0xFF1B243D);
        }
        break;
    }

    final skyMid = Color.lerp(skyTop, skyHorizon, isSunset ? 0.42 : 0.48)!;
    final fogColor = Color.lerp(skyHorizon, skyMid, isNight ? 0.35 : 0.18)!;
    final fogMax = scenery == Regatta3DScenery.phnomPenh ? 0.84 : 0.72;

    return LightingTheme3D(
      skyTop: skyTop,
      skyMid: skyMid,
      skyHorizon: skyHorizon,
      fogColor: fogColor,
      sunColor: sunColor,
      sunDir: sunDir,
      waterDeep: waterDeep,
      waterShallow: waterShallow,
      mountainColor: mountainColor,
      treeDark: treeDark,
      treeLight: treeLight,
      isNight: isNight,
      isSunset: isSunset,
      lightFactor: lightFactor,
      fogMax: fogMax,
    );
  }
}

typedef ProjectFn = Proj3D? Function(Vec3 p);

/// Rendu modulaire 3D des décors urbains (Paris, New York, Venise, Le Caire)
/// et du décor Nature, optimisé 60 FPS pour Flutter CustomPainter.
class Regatta3DSceneryRenderer {
  final Regatta3DScenery scenery;
  final Regatta3DQuality quality;
  final LightingTheme3D theme;
  final ProjectFn project;
  final Vec3 camPos;
  final int maxLanes;
  final double elapsed;
  final double targetDistance;
  final bool perfThrottled;

  bool get _ultra => quality == Regatta3DQuality.ultra && !perfThrottled;
  double get _sunSide => theme.sunDir.z >= 0 ? 1.0 : -1.0;

  final Paint _fillPaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke;
  final Path _quadPath = Path();

  /// Couleur du dessus du quai de la ville courante (null en décor Nature) :
  /// sert à redessiner le parapet devant les jambes des spectateurs.
  Color? _quayCap;

  Regatta3DSceneryRenderer({
    required this.scenery,
    required this.quality,
    required this.theme,
    required this.project,
    required this.camPos,
    required this.maxLanes,
    required this.elapsed,
    this.targetDistance = 2000.0,
    this.perfThrottled = false,
  });

  double get _shoreZ => maxLanes * 6.5 * 0.5 + 5.5;

  /// Étoiles & lune en mode Nuit (appelé juste après le dégradé du ciel)
  void drawNightSkyExtras(Canvas canvas, Size size, double horizonY) {
    if (!theme.isNight) return;
    final starCount = quality == Regatta3DQuality.eco
        ? 22
        : (quality == Regatta3DQuality.ultra ? 72 : 44);
    for (int i = 0; i < starCount; i++) {
      final sx = (((i * 197 + 31) % 1000) / 1000.0) * size.width;
      final sy = (((i * 353 + 17) % 1000) / 1000.0) * (horizonY * 0.86);
      final twinkle = (0.45 + 0.55 * math.sin(elapsed * 2.2 + i * 1.7)).clamp(0.0, 1.0);
      final r = (i % 5 == 0) ? 1.5 : 0.95;
      canvas.drawCircle(
        Offset(sx, sy),
        r,
        Paint()..color = Colors.white.withOpacity((0.75 * twinkle).clamp(0.0, 1.0)),
      );
    }

    // Halo urbain doux à l'horizon pour les villes la nuit
    if (scenery != Regatta3DScenery.nature) {
      final glowRect = Rect.fromLTWH(0, horizonY - 46, size.width, 48);
      final glowColor = scenery == Regatta3DScenery.cairo ||
              scenery == Regatta3DScenery.istanbul ||
              scenery == Regatta3DScenery.budapest ||
              scenery == Regatta3DScenery.phnomPenh ||
              scenery == Regatta3DScenery.delft
          ? const Color(0xFFFFB74D)
          : const Color(0xFF4FC3F7);
      canvas.drawRect(
        glowRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              glowColor.withOpacity(0.0),
              glowColor.withOpacity(0.16),
            ],
          ).createShader(glowRect),
      );
    }
  }

  /// Silhouette d'horizon (montagnes, skylines urbaines ou pyramides de Gizeh)
  void drawHorizonBackdrop(Canvas canvas, Size size, double horizonY) {
    switch (scenery) {
      case Regatta3DScenery.nature:
        _drawNatureMountains(canvas, size, horizonY);
        break;
      case Regatta3DScenery.paris:
        _drawParisHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.newYork:
        _drawNewYorkHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.venice:
        _drawVeniceHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.cairo:
        _drawCairoHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.london:
        _drawLondonHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.istanbul:
        _drawIstanbulHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.budapest:
        _drawBudapestHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.phnomPenh:
        _drawPhnomPenhHorizon(canvas, size, horizonY);
        break;
      case Regatta3DScenery.delft:
        _drawDelftHorizon(canvas, size, horizonY);
        break;
    }
    if (_ultra) _horizonLandmarksUltra(canvas, size, horizonY);
  }

  /// Masque de sol continu et berges (appelé après `_drawWaterDetails`).
  /// Garantit que l'eau reste strictement confinée à l'intérieur des berges (Nature)
  /// et des quais en briques (Delft), sans jamais déborder sous les arbres ou spectateurs.
  void drawGroundAndBanks(Canvas canvas, Size size, double horizonY) {
    if (scenery == Regatta3DScenery.nature) {
      _drawNatureBanksAndTulips(canvas, size, horizonY);
    } else if (scenery == Regatta3DScenery.delft) {
      _drawDelftGroundAndPolders(canvas, size, horizonY);
    } else {
      _drawCityPromenade(canvas, size, horizonY);
    }
  }

  /// Sol continu des villes sous les quais. Les tronçons de quai qui passent
  /// derrière la caméra ne sont pas dessinés : sans ce fond, les spectateurs
  /// et le mobilier proches semblent flotter au-dessus de l'eau.
  void _drawCityPromenade(Canvas canvas, Size size, double horizonY) {
    final stone = switch (scenery) {
      Regatta3DScenery.paris => const Color(0xFFD1C7B7),
      Regatta3DScenery.newYork => const Color(0xFF7B8591),
      Regatta3DScenery.venice => const Color(0xFFECE7DD),
      Regatta3DScenery.cairo => const Color(0xFFDFC7A0),
      Regatta3DScenery.london => const Color(0xFFA2A7AC),
      Regatta3DScenery.istanbul => const Color(0xFFDDD3C0),
      Regatta3DScenery.budapest => const Color(0xFFD9C9B0),
      _ => const Color(0xFFD9C39E),
    };
    const samples = <double>[420, 320, 240, 180, 140, 105, 80, 60, 44, 32, 22, 14, 8, 4, 1.8, 0.8, -4, -10];
    final ground = _faceShade(stone, const Vec3(0, 1, 0), 0.94);

    for (final side in const [-1.0, 1.0]) {
      final top = <Offset>[];
      final water = <Offset>[];
      for (final d in samples) {
        final wx = camPos.x + d;
        final pTop = project(Vec3(wx, 1.35, side * _shoreZ));
        final pWater = project(Vec3(wx, -0.1, side * _shoreZ));
        if (pTop == null || pWater == null) continue;
        top.add(Offset(pTop.pt.dx, math.max(horizonY, pTop.pt.dy)));
        water.add(Offset(pWater.pt.dx, math.max(horizonY, pWater.pt.dy)));
      }
      if (top.length < 2) continue;

      final outerX = side < 0 ? -4.0 : size.width + 4.0;
      final plateau = Path()..moveTo(outerX, horizonY - 0.5);
      for (final pt in top) {
        plateau.lineTo(pt.dx, pt.dy);
      }
      plateau
        ..lineTo(top.last.dx, size.height + 2)
        ..lineTo(outerX, size.height + 2)
        ..close();
      _fillPaint.color = theme.applyFog(ground, 120.0);
      canvas.drawPath(plateau, _fillPaint);

      final wall = Path()..moveTo(top.first.dx, top.first.dy);
      for (final pt in top.skip(1)) {
        wall.lineTo(pt.dx, pt.dy);
      }
      for (final pt in water.reversed) {
        wall.lineTo(pt.dx, pt.dy);
      }
      wall.close();
      _fillPaint.color = theme.applyFog(Ultra3DDetails.darken(ground, 0.30), 70.0);
      canvas.drawPath(wall, _fillPaint);
    }
  }

  /// Collecte tous les objets 3D de décor (quais, immeubles, monuments, ponts, bateaux)
  void collectSceneryItems(List<RenderItem3D> items) {
    switch (scenery) {
      case Regatta3DScenery.nature:
        _collectNatureScenery(items);
        break;
      case Regatta3DScenery.paris:
        _collectParisScenery(items);
        break;
      case Regatta3DScenery.newYork:
        _collectNewYorkScenery(items);
        break;
      case Regatta3DScenery.venice:
        _collectVeniceScenery(items);
        break;
      case Regatta3DScenery.cairo:
        _collectCairoScenery(items);
        break;
      case Regatta3DScenery.london:
        _collectLondonScenery(items);
        break;
      case Regatta3DScenery.istanbul:
        _collectIstanbulScenery(items);
        break;
      case Regatta3DScenery.budapest:
        _collectBudapestScenery(items);
        break;
      case Regatta3DScenery.phnomPenh:
        _collectPhnomPenhScenery(items);
        break;
      case Regatta3DScenery.delft:
        _collectDelftScenery(items);
        break;
    }
    _collectSpectatorsAndFinishZone(items);
  }

  // ===========================================================================
  // HORIZON BACKDROPS
  // ===========================================================================

  void _drawNatureMountains(Canvas canvas, Size size, double horizonY) {
    if (_ultra) {
      final far = Path()..moveTo(0, horizonY + 1);
      for (int i = 0; i <= 24; i++) {
        final t = i / 24;
        final phase = t * 11.0 + camPos.x * 0.0008 + 1.7;
        final h = 26.0 +
            (math.sin(phase) * 0.5 + 0.5) * 30.0 +
            (math.sin(phase * 2.7) * 0.5 + 0.5) * 12.0;
        far.lineTo(t * size.width, horizonY - h);
      }
      far.lineTo(size.width, horizonY + 1);
      far.close();
      canvas.drawPath(
        far,
        Paint()
          ..color = Color.lerp(theme.mountainColor, theme.skyHorizon, 0.55)!
              .withOpacity(0.70),
      );
    }

    final path = Path()..moveTo(0, horizonY + 1);
    const steps = 16;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final phase = t * 8.0 + camPos.x * 0.002;
      final h = (math.sin(phase) * 0.5 + 0.5) * 26.0 +
          (math.cos(phase * 2.3) * 0.5 + 0.5) * 14.0;
      path.lineTo(x, horizonY - h);
    }
    path.lineTo(size.width, horizonY + 1);
    path.close();
    canvas.drawPath(
      path,
      Paint()..color = theme.mountainColor.withOpacity(0.65),
    );
  }

  void _drawParisHorizon(Canvas canvas, Size size, double horizonY) {
    final baseCol = theme.isNight
        ? const Color(0xFF131B2E)
        : theme.shade(const Color(0xFF5D6B82), 0.9);
    final paint = Paint()..color = baseCol.withOpacity(0.72);
    final parallax = (camPos.x * 0.06) % 240;

    // Ligne de toits parisiens + colline de Montmartre / Sacré-Cœur au loin
    final path = Path()..moveTo(0, horizonY + 1);
    for (double x = -40; x <= size.width + 40; x += 28) {
      final idx = ((x + parallax) / 28).floor();
      final h = 10.0 + ((idx * 17).abs() % 14);
      path.lineTo(x, horizonY - h);
      path.lineTo(x + 24, horizonY - h);
    }
    path.lineTo(size.width, horizonY + 1);
    path.close();
    canvas.drawPath(path, paint);

    // Silhouette Sacré-Cœur sur la butte
    final scX = size.width * 0.28 - (camPos.x * 0.015 % 60);
    final scBase = horizonY - 18;
    canvas.drawOval(
      Rect.fromCenter(center: Offset(scX, scBase - 12), width: 16, height: 22),
      paint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(scX - 11, scBase - 7), width: 9, height: 12),
      paint,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(scX + 11, scBase - 7), width: 9, height: 12),
      paint,
    );

    // Silhouette Tour Eiffel lointaine au centre-droit de l'horizon
    final etX = size.width * 0.72 - (camPos.x * 0.012 % 50);
    final etPath = Path()
      ..moveTo(etX - 14, horizonY + 1)
      ..quadraticBezierTo(etX - 5, horizonY - 28, etX - 2, horizonY - 64)
      ..lineTo(etX, horizonY - 74)
      ..lineTo(etX + 2, horizonY - 64)
      ..quadraticBezierTo(etX + 5, horizonY - 28, etX + 14, horizonY + 1)
      ..close();
    canvas.drawPath(etPath, paint);
    if (theme.lightsOn) {
      canvas.drawCircle(
        Offset(etX, horizonY - 72),
        2.4,
        Paint()..color = const Color(0xFFFFE082).withOpacity(0.9),
      );
    }
  }

  void _drawNewYorkHorizon(Canvas canvas, Size size, double horizonY) {
    final farCol = theme.isNight
        ? const Color(0xFF0E182D)
        : theme.shade(const Color(0xFF48607A), 0.9);
    final nearCol = theme.isNight
        ? const Color(0xFF14223D)
        : theme.shade(const Color(0xFF364B63), 0.95);
    final parallax = (camPos.x * 0.05) % 300;

    // Skyline dense multi-niveaux
    final farPaint = Paint()..color = farCol.withOpacity(0.75);
    final nearPaint = Paint()..color = nearCol.withOpacity(0.88);
    final winPaint = Paint()..color = const Color(0xFFFFE082).withOpacity(theme.isNight ? 0.65 : 0.35);

    const colW = 18.0;
    for (double x = -colW; x < size.width + colW; x += colW) {
      final idx = ((x + parallax) / colW).floor();
      final h = 18.0 + ((idx * 37).abs() % 48);
      final w = colW - 2;
      final rect = Rect.fromLTWH(x, horizonY - h, w, h + 1);
      canvas.drawRect(rect, idx.isEven ? nearPaint : farPaint);

      // Antennes & flèches emblématiques (Empire State / One WTC style)
      if (idx % 7 == 0) {
        final cx = x + w * 0.5;
        canvas.drawRect(Rect.fromLTWH(cx - 3.5, horizonY - h - 10, 7, 10), nearPaint);
        canvas.drawLine(
          Offset(cx, horizonY - h - 10),
          Offset(cx, horizonY - h - 26),
          Paint()
            ..color = nearCol
            ..strokeWidth = 1.6,
        );
        if (theme.lightsOn) {
          final blink = (math.sin(elapsed * 3.0 + idx) > 0) ? 1.0 : 0.35;
          canvas.drawCircle(
            Offset(cx, horizonY - h - 26),
            1.8,
            Paint()..color = Colors.redAccent.withOpacity(blink),
          );
        }
      }

      // Fenêtres illuminées sur la skyline la nuit / coucher de soleil
      if (theme.lightsOn && quality != Regatta3DQuality.eco && h > 26) {
        for (double wy = horizonY - h + 4; wy < horizonY - 4; wy += 6) {
          for (double wx = x + 3; wx < x + w - 3; wx += 4.5) {
            if (((idx * 13 + wy.toInt() * 7 + wx.toInt()) % 5) < 2) {
              canvas.drawRect(Rect.fromLTWH(wx, wy, 2.0, 2.5), winPaint);
            }
          }
        }
      }
    }
  }

  void _drawVeniceHorizon(Canvas canvas, Size size, double horizonY) {
    final baseCol = theme.isNight
        ? const Color(0xFF151C2E)
        : theme.shade(const Color(0xFF6B6570), 0.9);
    final paint = Paint()..color = baseCol.withOpacity(0.68);

    // Îles basses de la lagune + dômes (Salute / San Giorgio) + campaniles
    canvas.drawRect(Rect.fromLTWH(0, horizonY - 6, size.width, 7), paint);
    final positions = [0.18, 0.44, 0.68, 0.86];
    for (int i = 0; i < positions.length; i++) {
      final cx = size.width * positions[i];
      if (i.isEven) {
        // Dôme byzantin
        canvas.drawArc(
          Rect.fromCenter(center: Offset(cx, horizonY - 6), width: 32, height: 28),
          math.pi,
          math.pi,
          true,
          paint,
        );
        canvas.drawRect(Rect.fromLTWH(cx - 2, horizonY - 25, 4, 6), paint);
      } else {
        // Campanile vénitien lointain
        canvas.drawRect(Rect.fromLTWH(cx - 4, horizonY - 38, 8, 34), paint);
        final spire = Path()
          ..moveTo(cx - 5, horizonY - 38)
          ..lineTo(cx, horizonY - 50)
          ..lineTo(cx + 5, horizonY - 38)
          ..close();
        canvas.drawPath(spire, paint);
      }
    }
  }

  void _drawCairoHorizon(Canvas canvas, Size size, double horizonY) {
    // Dunes désertiques chaudes
    final duneCol = theme.isNight
        ? const Color(0xFF1A1826)
        : theme.shade(const Color(0xFFC9A673), 0.88);
    final dunePath = Path()..moveTo(0, horizonY + 1);
    for (int i = 0; i <= 14; i++) {
      final t = i / 14;
      final x = t * size.width;
      final h = 6.0 + math.sin(t * 7.0 + camPos.x * 0.001) * 4.5;
      dunePath.lineTo(x, horizonY - h);
    }
    dunePath.lineTo(size.width, horizonY + 1);
    dunePath.close();
    canvas.drawPath(dunePath, Paint()..color = duneCol.withOpacity(0.82));

    // Les 3 grandes Pyramides de Gizeh (face ensoleillée + face ombrée)
    final litCol = theme.isNight
        ? const Color(0xFF5A4A35)
        : theme.shade(const Color(0xFFE5C185), 1.0);
    final shadowCol = theme.isNight
        ? const Color(0xFF2B241E)
        : theme.shade(const Color(0xFFA6814E), 0.95);

    void drawPyramid(double cx, double halfW, double h) {
      final leftFace = Path()
        ..moveTo(cx, horizonY - h)
        ..lineTo(cx - halfW, horizonY + 1)
        ..lineTo(cx + halfW * 0.14, horizonY + 1)
        ..close();
      final rightFace = Path()
        ..moveTo(cx, horizonY - h)
        ..lineTo(cx + halfW * 0.14, horizonY + 1)
        ..lineTo(cx + halfW, horizonY + 1)
        ..close();
      canvas.drawPath(leftFace, Paint()..color = litCol);
      canvas.drawPath(rightFace, Paint()..color = shadowCol);
    }

    final shift = (camPos.x * 0.01) % 36;
    drawPyramid(size.width * 0.28 - shift, 54, 46); // Khéops
    drawPyramid(size.width * 0.44 - shift, 44, 38); // Khéphren
    drawPyramid(size.width * 0.56 - shift, 28, 24); // Mykérinos

    // Silhouette du Sphinx devant les pyramides
    final spX = size.width * 0.36 - shift;
    final sphinxPaint = Paint()..color = shadowCol;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(spX - 14, horizonY - 8, 28, 9),
        const Radius.circular(3),
      ),
      sphinxPaint,
    );
    canvas.drawCircle(Offset(spX + 9, horizonY - 12), 5.0, sphinxPaint);
  }

  void _drawLondonHorizon(Canvas canvas, Size size, double horizonY) {
    final farSil = theme.isNight
        ? const Color(0xFF0B1426)
        : Color.lerp(theme.shade(const Color(0xFF4B6078), 0.85), theme.fogColor, 0.42)!;
    final silColor = theme.isNight
        ? const Color(0xFF101C33)
        : Color.lerp(theme.shade(const Color(0xFF394B61), 0.80), theme.fogColor, 0.24)!;
    final accentSil = Color.lerp(silColor, theme.skyHorizon, 0.22)!;
    final shift = (camPos.x * 0.025) % 90;

    // Plan lointain brumeux de la City
    _fillPaint.color = farSil;
    for (int i = -1; i < 18; i++) {
      final bx = i * (size.width / 15.0) - shift * 0.22;
      final bh = 18.0 + ((i * 23 + 11) % 30);
      canvas.drawRect(
        Rect.fromLTWH(bx, horizonY - bh, size.width / 15.5, bh + 1),
        _fillPaint,
      );
    }

    // Skyline basse continue de Londres (premier plan d'horizon)
    _fillPaint.color = silColor;
    for (int i = -1; i < 16; i++) {
      final bx = i * (size.width / 13.0) - shift * 0.4;
      final bh = 11.0 + ((i * 19 + 5) % 20);
      canvas.drawRect(
        Rect.fromLTWH(bx, horizonY - bh, size.width / 12.6, bh + 1),
        _fillPaint,
      );
    }

    // Cathédrale Saint-Paul (tambour, dôme, lanterne et croix)
    final stPaulX = size.width * 0.24 - shift * 0.2;
    canvas.drawRect(
      Rect.fromCenter(center: Offset(stPaulX, horizonY - 12), width: 26, height: 14),
      _fillPaint,
    );
    canvas.drawArc(
      Rect.fromCenter(center: Offset(stPaulX, horizonY - 18), width: 28, height: 28),
      math.pi,
      math.pi,
      true,
      _fillPaint,
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset(stPaulX, horizonY - 33), width: 5, height: 6),
      _fillPaint,
    );
    _strokePaint
      ..color = silColor
      ..strokeWidth = 1.6;
    canvas.drawLine(Offset(stPaulX, horizonY - 36), Offset(stPaulX, horizonY - 42), _strokePaint);

    // 20 Fenchurch Street (Walkie-Talkie)
    final wtX = size.width * 0.44 - shift * 0.2;
    _quadPath
      ..reset()
      ..moveTo(wtX - 7, horizonY + 1)
      ..lineTo(wtX - 9.5, horizonY - 44)
      ..quadraticBezierTo(wtX, horizonY - 49, wtX + 9.5, horizonY - 44)
      ..lineTo(wtX + 7, horizonY + 1)
      ..close();
    canvas.drawPath(_quadPath, _fillPaint);

    // The Gherkin (30 St Mary Axe) avec facette éclairée
    final gherkinX = size.width * 0.57 - shift * 0.2;
    canvas.drawOval(
      Rect.fromCenter(center: Offset(gherkinX, horizonY - 21), width: 15, height: 44),
      _fillPaint,
    );
    _strokePaint
      ..color = accentSil.withOpacity(0.55)
      ..strokeWidth = 1.0;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(gherkinX - 1.5, horizonY - 21), width: 11, height: 40),
      -math.pi * 0.65,
      math.pi * 0.6,
      false,
      _strokePaint,
    );

    // The Shard (flèche facettée emblématique)
    final shardX = size.width * 0.74 - shift * 0.2;
    _quadPath
      ..reset()
      ..moveTo(shardX - 11, horizonY + 1)
      ..lineTo(shardX - 1.2, horizonY - 70)
      ..lineTo(shardX + 1.4, horizonY - 66)
      ..lineTo(shardX + 11, horizonY + 1)
      ..close();
    canvas.drawPath(_quadPath, _fillPaint);

    // Facette vitrée éclairée sur The Shard
    _quadPath
      ..reset()
      ..moveTo(shardX, horizonY + 1)
      ..lineTo(shardX - 1.2, horizonY - 70)
      ..lineTo(shardX + 5.5, horizonY + 1)
      ..close();
    _fillPaint.color = accentSil.withOpacity(0.45);
    canvas.drawPath(_quadPath, _fillPaint);

    if (theme.lightsOn) {
      _fillPaint.color = const Color(0xFFFFD57A);
      canvas.drawCircle(Offset(shardX, horizonY - 70), 2.0, _fillPaint);
    }
  }

  void _drawIstanbulHorizon(Canvas canvas, Size size, double horizonY) {
    final hillCol = theme.isNight
        ? const Color(0xFF10152B)
        : theme.shade(const Color(0xFF43536B), 0.8);
    final paint = Paint()..color = hillCol;
    final shift = (camPos.x * 0.02) % 80;

    // Collines d'Istanbul
    final hillPath = Path()..moveTo(0, horizonY + 1);
    for (int i = 0; i <= 14; i++) {
      final t = i / 14.0;
      final px = t * size.width;
      final h = 10.0 + 14.0 * math.sin(t * math.pi * 3.0 + 0.5).abs();
      hillPath.lineTo(px, horizonY - h);
    }
    hillPath
      ..lineTo(size.width, horizonY + 1)
      ..close();
    canvas.drawPath(hillPath, paint);

    // Silhouettes de grandes mosquées ottomanes sur les collines
    void drawMosqueSilhouette(double cx, double scale) {
      final baseY = horizonY - 14.0 * scale;
      canvas.drawArc(
        Rect.fromCenter(center: Offset(cx, baseY), width: 30 * scale, height: 24 * scale),
        math.pi,
        math.pi,
        true,
        paint,
      );
      for (final dx in [-18.0 * scale, -13.0 * scale, 13.0 * scale, 18.0 * scale]) {
        canvas.drawLine(
          Offset(cx + dx, horizonY),
          Offset(cx + dx, baseY - 22 * scale),
          Paint()
            ..color = hillCol
            ..strokeWidth = 1.8 * scale,
        );
      }
    }

    drawMosqueSilhouette(size.width * 0.28 - shift * 0.2, 0.95);
    drawMosqueSilhouette(size.width * 0.68 - shift * 0.2, 1.1);
  }

  // ===========================================================================
  // 3D GEOMETRY HELPERS
  // ===========================================================================

  Color _faceShade(Color base, Vec3 normal, [double boost = 1.0]) {
    return theme.faceShade(base, normal, boost);
  }

  void _drawQuad3D(Canvas canvas, Vec3 a, Vec3 b, Vec3 c, Vec3 d, Color color,
      {Color? strokeColor, double strokeWidth = 0.8, bool occlusion = false}) {
    final pa = project(a);
    final pb = project(b);
    final pc = project(c);
    final pd = project(d);
    if (pa == null || pb == null || pc == null || pd == null) return;

    final avgDepth = (pa.depth + pb.depth + pc.depth + pd.depth) * 0.25;
    final fogged = theme.applyFog(color, avgDepth);

    _quadPath
      ..reset()
      ..moveTo(pa.pt.dx, pa.pt.dy)
      ..lineTo(pb.pt.dx, pb.pt.dy)
      ..lineTo(pc.pt.dx, pc.pt.dy)
      ..lineTo(pd.pt.dx, pd.pt.dy)
      ..close();
    _fillPaint.color = fogged;
    if (occlusion && _ultra && avgDepth < 150) {
      final bounds = _quadPath.getBounds();
      if (bounds.height > 10) {
        _fillPaint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.55, 1.0],
          colors: [
            Ultra3DDetails.lighten(fogged, 0.10),
            fogged,
            Ultra3DDetails.darken(fogged, 0.24),
          ],
        ).createShader(bounds);
      }
    }
    canvas.drawPath(_quadPath, _fillPaint);
    _fillPaint.shader = null;
    if (strokeColor != null) {
      _strokePaint
        ..color = theme.applyFog(strokeColor, avgDepth)
        ..strokeWidth = strokeWidth;
      canvas.drawPath(_quadPath, _strokePaint);
    }
  }

  /// Dessine un prisme 3D complet orienté vers le fleuve (face avant, face latérale et toit)
  void _drawBox3D(
    Canvas canvas, {
    required double x0,
    required double x1,
    required double y0,
    required double y1,
    required double zFront,
    required double zBack,
    required double side,
    required Color frontColor,
    required Color sideColor,
    required Color topColor,
    Color? strokeColor,
  }) {
    final frontNormal = Vec3(0, 0, -side);
    const sideNormal = Vec3(-1, 0, 0);
    const topNormal = Vec3(0, 1, 0);

    // Face latérale (tournée vers -X)
    _drawQuad3D(
      canvas,
      Vec3(x0, y0, zFront),
      Vec3(x0, y1, zFront),
      Vec3(x0, y1, zBack),
      Vec3(x0, y0, zBack),
      _faceShade(sideColor, sideNormal, 0.94),
      strokeColor: strokeColor,
      strokeWidth: 0.55,
      occlusion: true,
    );

    // Face principale (donnant sur le fleuve)
    _drawQuad3D(
      canvas,
      Vec3(x0, y0, zFront),
      Vec3(x1, y0, zFront),
      Vec3(x1, y1, zFront),
      Vec3(x0, y1, zFront),
      _faceShade(frontColor, frontNormal),
      strokeColor: strokeColor,
      strokeWidth: 0.65,
      occlusion: true,
    );

    // Toit / face supérieure
    _drawQuad3D(
      canvas,
      Vec3(x0, y1, zFront),
      Vec3(x1, y1, zFront),
      Vec3(x1, y1, zBack),
      Vec3(x0, y1, zBack),
      _faceShade(topColor, topNormal, 1.06),
      strokeColor: strokeColor,
      strokeWidth: 0.5,
    );

    // Arête sommitale qui accroche la lumière
    if (_ultra) {
      final a = project(Vec3(x0, y1, zFront));
      final b = project(Vec3(x1, y1, zFront));
      if (a != null && b != null && a.depth < 140) {
        _strokePaint
          ..color = theme.sunColor.withOpacity(theme.isNight ? 0.18 : 0.46)
          ..strokeWidth = (a.scale * 0.07).clamp(0.6, 2.0);
        canvas.drawLine(a.pt, b.pt, _strokePaint);
      }
    }
  }

  /// Dessine un bâtiment 3D détaillé (volume complet, ombrage solaire, corniches,
  /// rez-de-chaussée, balcons, toitures 3D variées et fenêtres sur les 2 faces)
  void _addBuilding3D(
    List<RenderItem3D> items, {
    required double x,
    required double zFront,
    required double side, // -1 ou +1
    required double lengthX,
    required double depthZ,
    required double heightY,
    required Color frontColor,
    required Color sideColor,
    required Color roofColor,
    required int seed,
    bool mansardRoof = false,
    bool gabledRoof = false,
    bool domedRoof = false,
    bool glassTower = false,
    bool archedWindows = false,
    bool hasBalconies = false,
    bool hasSetback = false,
    bool rooftopWaterTower = false,
  }) {
    final centerProj = project(Vec3(x + lengthX * 0.5, heightY * 0.4, zFront));
    if (centerProj == null) return;
    final zBack = zFront + side * depthZ;
    final roofH = mansardRoof
        ? heightY * 0.22
        : (gabledRoof ? heightY * 0.20 : 0.0);
    final wallTop = heightY - roofH;
    final frontNormal = Vec3(0, 0, -side);
    const sideNormal = Vec3(-1, 0, 0);
    final edgeStroke = Colors.black.withOpacity(0.16);

    items.add(RenderItem3D(centerProj.depth, (canvas) {
      // 1. Corps principal en vrai volume 3D (face latérale + face avant + toit)
      _drawBox3D(
        canvas,
        x0: x,
        x1: x + lengthX,
        y0: 0,
        y1: wallTop,
        zFront: zFront,
        zBack: zBack,
        side: side,
        frontColor: frontColor,
        sideColor: sideColor,
        topColor: roofColor,
        strokeColor: edgeStroke,
      );

      // 2. Socle / rez-de-chaussée différencié (pierre plus sombre + baies/vitrines)
      if (wallTop > 7.0 && centerProj.depth < 185) {
        final gfH = (wallTop * 0.22).clamp(2.2, 3.6);
        final baseTone = Color.lerp(frontColor, Colors.black, 0.18)!;
        _drawQuad3D(
          canvas,
          Vec3(x, 0, zFront - side * 0.02),
          Vec3(x + lengthX, 0, zFront - side * 0.02),
          Vec3(x + lengthX, gfH, zFront - side * 0.02),
          Vec3(x, gfH, zFront - side * 0.02),
          _faceShade(baseTone, frontNormal),
        );
        // Baies de rez-de-chaussée / vitrines encastrées
        if (centerProj.depth < 125 && quality != Regatta3DQuality.eco) {
          final bays = (lengthX / 4.2).floor().clamp(1, 5);
          final bayStep = (lengthX - 1.2) / bays;
          for (int b = 0; b < bays; b++) {
            final bx0 = x + 0.6 + b * bayStep + 0.25;
            final bx1 = bx0 + bayStep * 0.58;
            final bayCol = theme.lightsOn && ((seed + b) % 2 == 0)
                ? const Color(0xFFFFD57A)
                : theme.shade(const Color(0xFF15202B), 0.85);
            _drawQuad3D(
              canvas,
              Vec3(bx0, 0.15, zFront - side * 0.04),
              Vec3(bx1, 0.15, zFront - side * 0.04),
              Vec3(bx1, gfH - 0.45, zFront - side * 0.04),
              Vec3(bx0, gfH - 0.45, zFront - side * 0.04),
              bayCol,
            );
          }
        }
        // Bandeau / corniche séparant le RDC des étages + ombre portée dessous
        _drawQuad3D(
          canvas,
          Vec3(x - 0.12, gfH - 0.16, zFront - side * 0.06),
          Vec3(x + lengthX + 0.12, gfH - 0.16, zFront - side * 0.06),
          Vec3(x + lengthX + 0.12, gfH, zFront - side * 0.06),
          Vec3(x - 0.12, gfH, zFront - side * 0.06),
          Colors.black.withOpacity(0.22),
        );
        _drawQuad3D(
          canvas,
          Vec3(x - 0.12, gfH, zFront - side * 0.14),
          Vec3(x + lengthX + 0.12, gfH, zFront - side * 0.14),
          Vec3(x + lengthX + 0.12, gfH + 0.34, zFront - side * 0.14),
          Vec3(x - 0.12, gfH + 0.34, zFront - side * 0.14),
          _faceShade(Color.lerp(frontColor, Colors.white, 0.26)!, frontNormal, 1.06),
        );
      }

      // 3. Corniche sommitale en saillie + ombre portée sous corniche
      if (!glassTower && centerProj.depth < 190) {
        final corniceColor = Color.lerp(frontColor, Colors.white, 0.30)!;
        _drawQuad3D(
          canvas,
          Vec3(x - 0.16, wallTop - 0.72, zFront - side * 0.08),
          Vec3(x + lengthX + 0.16, wallTop - 0.72, zFront - side * 0.08),
          Vec3(x + lengthX + 0.16, wallTop - 0.38, zFront - side * 0.08),
          Vec3(x - 0.16, wallTop - 0.38, zFront - side * 0.08),
          Colors.black.withOpacity(0.24),
        );
        _drawQuad3D(
          canvas,
          Vec3(x - 0.20, wallTop - 0.42, zFront - side * 0.24),
          Vec3(x + lengthX + 0.20, wallTop - 0.42, zFront - side * 0.24),
          Vec3(x + lengthX + 0.20, wallTop + 0.14, zFront - side * 0.24),
          Vec3(x - 0.20, wallTop + 0.14, zFront - side * 0.24),
          _faceShade(corniceColor, frontNormal, 1.08),
        );
      }

      // 4. Toiture 3D complète selon le style architectural
      if (mansardRoof) {
        final insetX = math.min(1.1, lengthX * 0.12);
        final insetZ = math.min(2.0, depthZ * 0.24);
        final zRidgeFront = zFront + side * insetZ;
        final zRidgeBack = zBack - side * insetZ;
        // Pan latéral de la mansarde
        _drawQuad3D(
          canvas,
          Vec3(x, wallTop, zFront),
          Vec3(x + insetX, heightY, zRidgeFront),
          Vec3(x + insetX, heightY, zRidgeBack),
          Vec3(x, wallTop, zBack),
          _faceShade(roofColor, Vec3(-0.7, 0.7, 0), 0.9),
          strokeColor: edgeStroke,
          strokeWidth: 0.5,
        );
        // Pan avant de la mansarde
        _drawQuad3D(
          canvas,
          Vec3(x, wallTop, zFront),
          Vec3(x + lengthX, wallTop, zFront),
          Vec3(x + lengthX - insetX, heightY, zRidgeFront),
          Vec3(x + insetX, heightY, zRidgeFront),
          _faceShade(roofColor, Vec3(0, 0.65, -side * 0.75)),
          strokeColor: edgeStroke,
          strokeWidth: 0.5,
        );
        // Terrasse sommitale de la mansarde
        _drawQuad3D(
          canvas,
          Vec3(x + insetX, heightY, zRidgeFront),
          Vec3(x + lengthX - insetX, heightY, zRidgeFront),
          Vec3(x + lengthX - insetX, heightY, zRidgeBack),
          Vec3(x + insetX, heightY, zRidgeBack),
          _faceShade(roofColor, const Vec3(0, 1, 0), 1.08),
        );
        // Cheminées parisiennes/londoniennes
        if (centerProj.depth < 140 && quality != Regatta3DQuality.eco) {
          for (final cx in [x + lengthX * 0.28, x + lengthX * 0.72]) {
            _drawBox3D(
              canvas,
              x0: cx - 0.35,
              x1: cx + 0.35,
              y0: heightY,
              y1: heightY + 1.35,
              zFront: zRidgeFront + side * 0.4,
              zBack: zRidgeFront + side * 1.1,
              side: side,
              frontColor: const Color(0xFFA97458),
              sideColor: const Color(0xFF835842),
              topColor: const Color(0xFF5D4037),
            );
          }
        }
      } else if (gabledRoof) {
        final zMid = (zFront + zBack) * 0.5;
        // Versant avant en pente
        _drawQuad3D(
          canvas,
          Vec3(x, wallTop, zFront),
          Vec3(x + lengthX, wallTop, zFront),
          Vec3(x + lengthX, heightY, zMid),
          Vec3(x, heightY, zMid),
          _faceShade(roofColor, Vec3(0, 0.7, -side * 0.7)),
          strokeColor: edgeStroke,
          strokeWidth: 0.5,
        );
        // Pignon latéral triangulaire
        final pA = project(Vec3(x, wallTop, zFront));
        final pB = project(Vec3(x, heightY, zMid));
        final pC = project(Vec3(x, wallTop, zBack));
        if (pA != null && pB != null && pC != null) {
          final gable = Path()
            ..moveTo(pA.pt.dx, pA.pt.dy)
            ..lineTo(pB.pt.dx, pB.pt.dy)
            ..lineTo(pC.pt.dx, pC.pt.dy)
            ..close();
          canvas.drawPath(
            gable,
            Paint()..color = _faceShade(sideColor, sideNormal, 0.92),
          );
        }
        // Cheminée brique
        if (centerProj.depth < 140 && quality != Regatta3DQuality.eco) {
          _drawBox3D(
            canvas,
            x0: x + lengthX * 0.65,
            x1: x + lengthX * 0.65 + 0.85,
            y0: wallTop + roofH * 0.4,
            y1: heightY + 1.4,
            zFront: zMid - side * 0.3,
            zBack: zMid + side * 0.5,
            side: side,
            frontColor: const Color(0xFF9C4C3A),
            sideColor: const Color(0xFF7B3B2D),
            topColor: const Color(0xFF4E342E),
          );
        }
      } else if (hasSetback && wallTop > 18) {
        // Étage supérieur en retrait (gratte-ciel Art Déco / contemporain)
        final tierH = wallTop * 0.22;
        final insetX = lengthX * 0.16;
        final insetZ = depthZ * 0.16;
        _drawBox3D(
          canvas,
          x0: x + insetX,
          x1: x + lengthX - insetX,
          y0: wallTop,
          y1: wallTop + tierH,
          zFront: zFront + side * insetZ,
          zBack: zBack - side * insetZ,
          side: side,
          frontColor: frontColor,
          sideColor: sideColor,
          topColor: roofColor,
          strokeColor: edgeStroke,
        );
      } else {
        // Acrotère / rebord de toit plat
        _drawBox3D(
          canvas,
          x0: x,
          x1: x + lengthX,
          y0: wallTop,
          y1: wallTop + 0.48,
          zFront: zFront,
          zBack: zBack,
          side: side,
          frontColor: roofColor,
          sideColor: Color.lerp(roofColor, Colors.black, 0.12)!,
          topColor: Color.lerp(roofColor, Colors.white, 0.12)!,
        );
      }

      // Petit dôme ottoman/beaux-arts optionnel sur le toit
      if (domedRoof && centerProj.depth < 165) {
        final domeBase = project(Vec3(x + lengthX * 0.5, wallTop + 0.3, zFront + side * depthZ * 0.42));
        if (domeBase != null) {
          final dw = (domeBase.scale * math.min(lengthX * 0.52, 7.5)).clamp(8.0, 40.0);
          final dh = dw * 0.72;
          canvas.drawArc(
            Rect.fromCenter(center: domeBase.pt, width: dw, height: dh),
            math.pi,
            math.pi,
            true,
            Paint()..color = _faceShade(roofColor, const Vec3(0, 0.85, -0.5), 1.05),
          );
        }
      }

      // 5. Fenêtres détaillées sur la face avant + la face latérale
      if (centerProj.depth < 175 &&
          (quality != Regatta3DQuality.eco || centerProj.depth < 90)) {
        final floors = (wallTop / (glassTower ? 3.2 : 3.5)).floor().clamp(1, glassTower ? 14 : 6);
        final cols = (lengthX / (glassTower ? 2.6 : 3.3)).floor().clamp(1, 7);
        final startY = wallTop > 7.0 ? (wallTop * 0.22).clamp(2.2, 3.6) + 0.9 : 1.1;
        final usableH = math.max(2.0, wallTop - startY - 0.6);
        final stepY = usableH / floors;
        final stepX = (lengthX - 1.4) / cols;

        for (int f = 0; f < floors; f++) {
          final wy0 = startY + f * stepY;
          final wy1 = wy0 + stepY * (glassTower ? 0.72 : 0.56);
          for (int c = 0; c < cols; c++) {
            final wx0 = x + 0.7 + c * stepX;
            final wx1 = wx0 + stepX * (glassTower ? 0.76 : 0.54);
            final lit = ((seed + f * 7 + c * 13) % 5) < (theme.isNight ? 3 : 2);
            final warmGlow = ((seed + f * 3 + c * 5) % 4) == 0;
            final Color winColor;
            if (theme.lightsOn && lit) {
              winColor = glassTower
                  ? (((seed + f + c) % 3 == 0)
                      ? const Color(0xFFB3E5FC)
                      : const Color(0xFFFFE082))
                  : (warmGlow
                      ? const Color(0xFFFFE082)
                      : const Color(0xFFFFC966));
            } else if (glassTower) {
              final bandT = ((f + c) % 3 == 0) ? 0.36 : 0.22;
              final skyTint = Color.lerp(const Color(0xFF3E6A8A), theme.skyHorizon, bandT)!;
              winColor = _faceShade(skyTint, frontNormal, 1.08);
            } else {
              // Reflet vitré bleuté / ciel subtil au lieu d'un simple rectangle noir
              final glassBase = Color.lerp(
                const Color(0xFF24374A),
                theme.skyHorizon,
                theme.isNight ? 0.08 : 0.28,
              )!;
              winColor = _faceShade(glassBase, frontNormal, 0.96);
            }

            // Cadre clair discret + appui de fenêtre pour les bâtiments en pierre/brique
            if (!glassTower && centerProj.depth < 120 && quality != Regatta3DQuality.eco) {
              _drawQuad3D(
                canvas,
                Vec3(wx0 - 0.10, wy0 - 0.12, zFront - side * 0.03),
                Vec3(wx1 + 0.10, wy0 - 0.12, zFront - side * 0.03),
                Vec3(wx1 + 0.10, wy1 + 0.10, zFront - side * 0.03),
                Vec3(wx0 - 0.10, wy1 + 0.10, zFront - side * 0.03),
                _faceShade(Color.lerp(frontColor, Colors.white, 0.32)!, frontNormal, 1.05),
              );
            }

            // Halo des fenêtres allumées
            if (_ultra && theme.lightsOn && lit && centerProj.depth < 90) {
              _drawQuad3D(
                canvas,
                Vec3(wx0 - 0.28, wy0 - 0.28, zFront - side * 0.04),
                Vec3(wx1 + 0.28, wy0 - 0.28, zFront - side * 0.04),
                Vec3(wx1 + 0.28, wy1 + 0.28, zFront - side * 0.04),
                Vec3(wx0 - 0.28, wy1 + 0.28, zFront - side * 0.04),
                winColor.withOpacity(0.22),
              );
            }

            _drawQuad3D(
              canvas,
              Vec3(wx0, wy0, zFront - side * 0.05),
              Vec3(wx1, wy0, zFront - side * 0.05),
              Vec3(wx1, wy1, zFront - side * 0.05),
              Vec3(wx0, wy1, zFront - side * 0.05),
              winColor,
            );

            // Reflet vitré supérieur (lueur ciel en journée) sur les fenêtres proches
            if (!theme.isNight &&
                !(theme.lightsOn && lit) &&
                centerProj.depth < 105 &&
                quality != Regatta3DQuality.eco) {
              final sheenY0 = wy0 + (wy1 - wy0) * 0.56;
              _drawQuad3D(
                canvas,
                Vec3(wx0 + 0.04, sheenY0, zFront - side * 0.06),
                Vec3(wx1 - 0.04, sheenY0, zFront - side * 0.06),
                Vec3(wx1 - 0.04, wy1 - 0.04, zFront - side * 0.06),
                Vec3(wx0 + 0.04, wy1 - 0.04, zFront - side * 0.06),
                theme.skyHorizon.withOpacity(glassTower ? 0.34 : 0.24),
              );
            }

            // Reflet diagonal sur les vitres proches
            if (_ultra && !(theme.lightsOn && lit) && centerProj.depth < 80) {
              final g0 = project(Vec3(wx0 + (wx1 - wx0) * 0.18, wy0 + 0.1, zFront - side * 0.07));
              final g1 = project(Vec3(wx0 + (wx1 - wx0) * 0.62, wy1 - 0.1, zFront - side * 0.07));
              if (g0 != null && g1 != null) {
                _strokePaint
                  ..color = Colors.white.withOpacity(theme.isNight ? 0.10 : 0.30)
                  ..strokeWidth = (g0.scale * 0.07).clamp(0.6, 2.2);
                canvas.drawLine(g0.pt, g1.pt, _strokePaint);
              }
            }

            // Garde-corps / balcon en fer forgé
            if (hasBalconies && f.isOdd && centerProj.depth < 120) {
              final pBL = project(Vec3(wx0 - 0.06, wy0 + 0.28, zFront - side * 0.16));
              final pBR = project(Vec3(wx1 + 0.06, wy0 + 0.28, zFront - side * 0.16));
              if (pBL != null && pBR != null) {
                canvas.drawLine(
                  pBL.pt,
                  pBR.pt,
                  Paint()
                    ..color = theme.shade(const Color(0xFF202730))
                    ..strokeWidth = (pBL.scale * 0.1).clamp(0.8, 2.0),
                );
              }
            }

            if (archedWindows && f == 0) {
              final pL = project(Vec3(wx0, wy1 + 0.15, zFront - side * 0.06));
              final pR = project(Vec3(wx1, wy1 + 0.15, zFront - side * 0.06));
              if (pL != null && pR != null) {
                canvas.drawLine(
                  pL.pt,
                  pR.pt,
                  Paint()
                    ..color = Colors.white.withOpacity(theme.isNight ? 0.25 : 0.55)
                    ..strokeWidth = 1.2,
                );
              }
            }
          }
        }

        // Fenêtres sur la face latérale (visible vers -X) pour renforcer le volume 3D
        if (centerProj.depth < 135 && quality != Regatta3DQuality.eco) {
          final sideCols = (depthZ / 4.2).floor().clamp(1, 3);
          final stepZ = (depthZ - 1.6) / sideCols;
          for (int f = 0; f < floors; f += 1) {
            final wy0 = startY + f * stepY;
            final wy1 = wy0 + stepY * (glassTower ? 0.70 : 0.54);
            for (int sc = 0; sc < sideCols; sc++) {
              final wz0 = zFront + side * (0.8 + sc * stepZ);
              final wz1 = wz0 + side * (stepZ * 0.56);
              final litSide = ((seed + f * 11 + sc * 5) % 5) < (theme.isNight ? 3 : 1);
              final sWinCol = (theme.lightsOn && litSide)
                  ? const Color(0xFFFFD57A)
                  : _faceShade(const Color(0xFF1A2530), sideNormal);
              _drawQuad3D(
                canvas,
                Vec3(x - 0.04, wy0, wz0),
                Vec3(x - 0.04, wy0, wz1),
                Vec3(x - 0.04, wy1, wz1),
                Vec3(x - 0.04, wy1, wz0),
                sWinCol,
              );
            }
          }
        }
      }

      // 6. Château d'eau typique sur les toits de New York
      if (rooftopWaterTower && centerProj.depth < 140) {
        final tx = x + lengthX * 0.7;
        final tz = zFront + side * 2.2;
        final base = project(Vec3(tx, wallTop, tz));
        final top = project(Vec3(tx, wallTop + 3.2, tz));
        if (base != null && top != null) {
          final w = (base.scale * 1.1).clamp(2.5, 10.0);
          final h = (base.pt.dy - top.pt.dy).abs();
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(base.pt.dx, base.pt.dy - h * 0.55),
              width: w,
              height: h * 0.65,
            ),
            Paint()..color = theme.shade(const Color(0xFF6D4C41)),
          );
          final cone = Path()
            ..moveTo(base.pt.dx - w * 0.6, base.pt.dy - h * 0.85)
            ..lineTo(base.pt.dx, top.pt.dy - h * 0.15)
            ..lineTo(base.pt.dx + w * 0.6, base.pt.dy - h * 0.85)
            ..close();
          canvas.drawPath(cone, Paint()..color = theme.shade(const Color(0xFF4E342E)));
        }
      }
    }));
  }

  /// Quai continu en pierre le long de la berge + parapet + lampadaires
  void _addQuaySegment(
    List<RenderItem3D> items, {
    required double x,
    required double lengthX,
    required double side,
    required Color stoneColor,
    required Color capColor,
    required bool withLamp,
    required Color lampColor,
  }) {
    _quayCap = capColor;
    final zEdge = side * _shoreZ;
    final pCenter = project(Vec3(x + lengthX * 0.5, 0.8, zEdge));
    if (pCenter == null) return;
    final wallNormal = Vec3(0, 0, -side);

    items.add(RenderItem3D(pCenter.depth, (canvas) {
      // Mur de quai vertical ombragé directionnellement
      _drawQuad3D(
        canvas,
        Vec3(x, -0.1, zEdge),
        Vec3(x + lengthX, -0.1, zEdge),
        Vec3(x + lengthX, 1.35, zEdge),
        Vec3(x, 1.35, zEdge),
        _faceShade(stoneColor, wallNormal),
      );

      // Ligne humide au ras de l'eau (renforce l'ancrage berge/eau)
      if (pCenter.depth < 160) {
        _drawQuad3D(
          canvas,
          Vec3(x, -0.1, zEdge - side * 0.02),
          Vec3(x + lengthX, -0.1, zEdge - side * 0.02),
          Vec3(x + lengthX, 0.28, zEdge - side * 0.02),
          Vec3(x, 0.28, zEdge - side * 0.02),
          _faceShade(Color.lerp(stoneColor, Colors.black, 0.38)!, wallNormal),
        );
      }

      // Promenade supérieure
      _drawQuad3D(
        canvas,
        Vec3(x, 1.35, zEdge),
        Vec3(x + lengthX, 1.35, zEdge),
        Vec3(x + lengthX, 1.35, zEdge + side * 4.5),
        Vec3(x, 1.35, zEdge + side * 4.5),
        _faceShade(capColor, const Vec3(0, 1, 0), 1.04),
      );

      // Parapet en pierre + piliers réguliers (repères visuels de vitesse)
      if (pCenter.depth < 155) {
        final parapetColor = Color.lerp(capColor, Colors.white, 0.14)!;
        _drawQuad3D(
          canvas,
          Vec3(x, 1.35, zEdge + side * 0.08),
          Vec3(x + lengthX, 1.35, zEdge + side * 0.08),
          Vec3(x + lengthX, 2.02, zEdge + side * 0.08),
          Vec3(x, 2.02, zEdge + side * 0.08),
          _faceShade(parapetColor, wallNormal, 1.02),
          strokeColor: Colors.black.withOpacity(0.16),
          strokeWidth: 0.6,
        );
        // Chaperon clair du parapet
        _drawQuad3D(
          canvas,
          Vec3(x, 2.02, zEdge + side * 0.02),
          Vec3(x + lengthX, 2.02, zEdge + side * 0.02),
          Vec3(x + lengthX, 2.16, zEdge + side * 0.02),
          Vec3(x, 2.16, zEdge + side * 0.02),
          _faceShade(Color.lerp(capColor, Colors.white, 0.28)!, const Vec3(0, 1, 0), 1.08),
        );
        // Pilier de balustrade en début de segment
        if (quality != Regatta3DQuality.eco && pCenter.depth < 120) {
          _drawBox3D(
            canvas,
            x0: x,
            x1: x + 0.75,
            y0: 1.35,
            y1: 2.38,
            zFront: zEdge - side * 0.04,
            zBack: zEdge + side * 0.55,
            side: side,
            frontColor: parapetColor,
            sideColor: stoneColor,
            topColor: Color.lerp(capColor, Colors.white, 0.32)!,
          );
        }
      }

      // Lampadaire urbain à crosse + halo + reflet lumineux sur l'eau
      if (withLamp && pCenter.depth < 170) {
        final lx = x + lengthX * 0.5;
        final lz = zEdge + side * 0.65;
        final pBase = project(Vec3(lx, 1.35, lz));
        final pTop = project(Vec3(lx, 5.4, lz));
        final pLantern = project(Vec3(lx, 5.25, lz - side * 0.65));
        if (pBase != null && pTop != null) {
          final poleCol = theme.applyFog(theme.shade(const Color(0xFF1E293B), 0.92), pCenter.depth);
          _strokePaint
            ..color = poleCol
            ..strokeWidth = (pBase.scale * 0.12).clamp(1.1, 2.8)
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(pBase.pt, pTop.pt, _strokePaint);

          final lanternPt = pLantern?.pt ?? pTop.pt;
          if (pLantern != null) {
            _strokePaint.strokeWidth = (pTop.scale * 0.08).clamp(0.8, 2.0);
            canvas.drawLine(pTop.pt, lanternPt, _strokePaint);
          }

          final r = (pTop.scale * 0.22).clamp(1.8, 5.4);
          if (theme.lightsOn) {
            _fillPaint.color = lampColor.withOpacity(0.24);
            canvas.drawCircle(lanternPt, r * 2.8, _fillPaint);
            _fillPaint.color = lampColor;
            canvas.drawCircle(lanternPt, r, _fillPaint);

            // Reflet scintillant dans l'eau
            final pRefl = project(Vec3(lx, 0.0, zEdge - side * 1.5));
            if (pRefl != null && quality != Regatta3DQuality.eco) {
              // Traînée brisée par le clapot plutôt qu'une pastille pleine
              _strokePaint
                ..strokeWidth = (r * 0.38).clamp(0.8, 2.0)
                ..strokeCap = StrokeCap.round;
              for (int k = 0; k < 5; k++) {
                final wobble = math.sin(elapsed * 3.2 + lx + k * 1.9) * r * 0.5;
                final half = r * (1.3 - k * 0.16);
                final dy = (k - 2) * r * 1.1;
                _strokePaint.color = lampColor.withOpacity(0.34 - k * 0.05);
                canvas.drawLine(
                  pRefl.pt.translate(wobble - half, dy),
                  pRefl.pt.translate(wobble + half, dy),
                  _strokePaint,
                );
              }
            }
          } else {
            _fillPaint.color = theme.applyFog(const Color(0xFFE2E8F0), pCenter.depth);
            canvas.drawCircle(lanternPt, r * 0.9, _fillPaint);
          }
        }
      }
    }));
  }

  // ===========================================================================
  // 1. NATURE (DÉCOR CLASSIQUE CONSERVÉ)
  // ===========================================================================

  /// Dessine les berges herbeuses continues (masquant strictement l'eau au-delà de _shoreZ)
  /// ainsi que des champs de fleurs colorées (inspiration tulipes des Pays-Bas) vers l'horizon.
  void _drawNatureBanksAndTulips(Canvas canvas, Size size, double horizonY) {
    final bankTopY = 1.35;
    final plateauZ = _shoreZ + 0.30;
    final waterEdgeZ = _shoreZ - 1.05;
    final grassBase = theme.shade(const Color(0xFF3E7A3E));
    final grassFar = theme.applyFog(grassBase, 220.0);
    final bankSlopeCol = theme.shade(const Color(0xFF4D6B36), 0.90);
    final wetEdgeCol = theme.shade(const Color(0xFF3D3326), 0.85);
    final ridgeCol = theme.shade(const Color(0xFF5FA14F), 1.05);

    const tulipPalette = [
      Color(0xFFE53935), // Rouge
      Color(0xFFFDD835), // Jaune
      Color(0xFFFB8C00), // Orange
      Color(0xFF8E24AA), // Violet
      Color(0xFFEC407A), // Rose
    ];

    // Points d'échantillonnage le long de X (du fond jusqu'à tout près de la caméra)
    const sampleDistances = <double>[
      420, 320, 240, 180, 140, 105, 80, 60, 44, 32, 22, 14, 8, 4, 1.8, 0.8
    ];

    for (final side in const [-1.0, 1.0]) {
      final outerEdgeX = side < 0 ? -4.0 : size.width + 4.0;
      final topPts = <Offset>[];
      final waterPts = <Offset>[];
      final midSlopePts = <Offset>[];

      for (final d in sampleDistances) {
        final wx = camPos.x + d;
        final pTop = project(Vec3(wx, bankTopY, side * plateauZ));
        final pWater = project(Vec3(wx, -0.02, side * waterEdgeZ));
        final pMid = project(Vec3(wx, 0.42, side * (waterEdgeZ + 0.45)));
        if (pTop != null) topPts.add(pTop.pt);
        if (pWater != null) waterPts.add(pWater.pt);
        if (pMid != null) midSlopePts.add(pMid.pt);
      }

      if (topPts.length < 2) continue;

      // 1. Plateau herbeux continu couvrant strictement tout l'extérieur du plan d'eau
      final groundPath = Path()..moveTo(outerEdgeX, horizonY - 0.5);
      for (final pt in topPts) {
        groundPath.lineTo(pt.dx, math.max(horizonY - 0.5, pt.dy));
      }
      groundPath
        ..lineTo(topPts.last.dx, size.height + 2)
        ..lineTo(outerEdgeX, size.height + 2)
        ..close();

      final groundRect = Rect.fromLTWH(0, horizonY, size.width, size.height - horizonY);
      _fillPaint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.35, 1.0],
        colors: [grassFar, Color.lerp(grassFar, grassBase, 0.65)!, grassBase],
      ).createShader(groundRect);
      canvas.drawPath(groundPath, _fillPaint);
      _fillPaint.shader = null;

      // 2. Champs de fleurs colorées (tulipes) derrière les sapins jusqu'à l'horizon
      final bandCount = quality == Regatta3DQuality.eco
          ? 4
          : (quality == Regatta3DQuality.ultra ? 10 : 7);
      final bandStartZ = _shoreZ + 16.5;
      const bandWidth = 11.5;

      for (int b = bandCount - 1; b >= 0; b--) {
        final zInner = bandStartZ + b * bandWidth;
        final zOuter = zInner + bandWidth - 0.6;
        final innerPts = <Offset>[];
        final outerPts = <Offset>[];
        double minY = size.height;
        double maxY = horizonY;

        for (final d in sampleDistances) {
          final wx = camPos.x + d;
          final pi = project(Vec3(wx, bankTopY + 0.04, side * zInner));
          final po = project(Vec3(wx, bankTopY + 0.04, side * zOuter));
          if (pi != null && po != null) {
            final iy = math.max(horizonY, pi.pt.dy);
            final oy = math.max(horizonY, po.pt.dy);
            innerPts.add(Offset(pi.pt.dx, iy));
            outerPts.add(Offset(po.pt.dx, oy));
            if (iy < minY) minY = iy;
            if (oy > maxY) maxY = oy;
          }
        }
        if (innerPts.length < 2) continue;

        final bandColor = theme.shade(
          tulipPalette[(b + (side > 0 ? 2 : 0)) % tulipPalette.length],
          0.95,
        );
        final bandFar = theme.applyFog(bandColor, 210.0, maxFog: 0.78);
        final stripPath = Path()..moveTo(innerPts.first.dx, innerPts.first.dy);
        for (int i = 1; i < innerPts.length; i++) {
          stripPath.lineTo(innerPts[i].dx, innerPts[i].dy);
        }
        for (int i = outerPts.length - 1; i >= 0; i--) {
          stripPath.lineTo(outerPts[i].dx, outerPts[i].dy);
        }
        stripPath.close();

        final rectH = math.max(1.0, maxY - minY);
        _fillPaint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [bandFar, bandColor],
        ).createShader(Rect.fromLTWH(0, minY, size.width, rectH));
        canvas.drawPath(stripPath, _fillPaint);
        _fillPaint.shader = null;
      }

      // Touches fleuries légères au premier plan des champs (mode Ultra uniquement)
      if (quality == Regatta3DQuality.ultra && !theme.isNight) {
        final dotStep = 14.0;
        final startX = ((camPos.x + 6) / dotStep).floor() * dotStep;
        final endX = camPos.x + 125;
        for (double fx = startX; fx <= endX; fx += dotStep) {
          final fIdx = (fx / dotStep).round().abs();
          for (int r = 0; r < 3; r++) {
            final fz = side * (bandStartZ + 2.2 + r * 9.5 + (fIdx % 3) * 1.4);
            final pF = project(Vec3(fx, bankTopY + 0.16, fz));
            if (pF == null || pF.pt.dy <= horizonY + 1) continue;
            final rad = (pF.scale * 0.22).clamp(1.2, 3.6);
            final c = tulipPalette[(fIdx + r + (side > 0 ? 1 : 0)) % tulipPalette.length];
            _fillPaint.color = theme.applyFog(theme.shade(c, 1.05), pF.depth);
            canvas.drawCircle(pF.pt, rad, _fillPaint);
          }
        }
      }

      // 3. Talus / berge naturelle inclinée entre l'eau et le plateau sec
      if (waterPts.length >= 2 && topPts.length == waterPts.length) {
        final slopePath = Path()..moveTo(topPts.first.dx, math.max(horizonY, topPts.first.dy));
        for (int i = 1; i < topPts.length; i++) {
          slopePath.lineTo(topPts[i].dx, math.max(horizonY, topPts[i].dy));
        }
        for (int i = waterPts.length - 1; i >= 0; i--) {
          slopePath.lineTo(waterPts[i].dx, math.max(horizonY, waterPts[i].dy));
        }
        slopePath.close();
        _fillPaint.color = bankSlopeCol;
        canvas.drawPath(slopePath, _fillPaint);

        // Bande de terre humide / gravier au ras de l'eau
        if (midSlopePts.length == waterPts.length) {
          final wetPath = Path()..moveTo(midSlopePts.first.dx, math.max(horizonY, midSlopePts.first.dy));
          for (int i = 1; i < midSlopePts.length; i++) {
            wetPath.lineTo(midSlopePts[i].dx, math.max(horizonY, midSlopePts[i].dy));
          }
          for (int i = waterPts.length - 1; i >= 0; i--) {
            wetPath.lineTo(waterPts[i].dx, math.max(horizonY, waterPts[i].dy));
          }
          wetPath.close();
          _fillPaint.color = wetEdgeCol;
          canvas.drawPath(wetPath, _fillPaint);
        }

        // Liseré herbeux net sur la crête de la berge
        final ridgePath = Path()..moveTo(topPts.first.dx, math.max(horizonY, topPts.first.dy));
        for (int i = 1; i < topPts.length; i++) {
          ridgePath.lineTo(topPts[i].dx, math.max(horizonY, topPts[i].dy));
        }
        _strokePaint
          ..color = ridgeCol
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round;
        canvas.drawPath(ridgePath, _strokePaint);
      }
    }
  }

  void _collectNatureScenery(List<RenderItem3D> items) {
    const bankTopY = 1.35;
    final step = quality == Regatta3DQuality.eco
        ? 36.0
        : (quality == Regatta3DQuality.ultra ? 16.0 : 24.0);
    final startX = ((camPos.x - 20) / step).floor() * step;
    final endX = camPos.x + 220;

    final shoreBaseZ = _shoreZ + 4.8;
    for (double tx = startX; tx <= endX; tx += step) {
      for (final side in [-1.0, 1.0]) {
        final tz = side * (shoreBaseZ + ((tx.abs() * 7) % 10));
        final base = project(Vec3(tx, bankTopY, tz));
        final top = project(Vec3(tx, bankTopY + 7.5 + ((tx.abs() * 3) % 4), tz));
        if (base == null || top == null) continue;
        final h = (base.pt.dy - top.pt.dy).abs();
        if (h < 3) continue;
        items.add(RenderItem3D(base.depth, (canvas) {
          // Légère ombre au pied du sapin sur l'herbe sèche
          _fillPaint.color = Colors.black.withOpacity(theme.isNight ? 0.25 : 0.16);
          canvas.drawOval(
            Rect.fromCenter(
              center: base.pt.translate(h * 0.08, 1.0),
              width: (h * 0.42).clamp(4.0, 26.0),
              height: (h * 0.12).clamp(1.6, 7.0),
            ),
            _fillPaint,
          );

          if (_ultra && h > 12) {
            Ultra3DDetails.pineTree(
              canvas,
              base: base.pt,
              top: top.pt,
              height: h,
              foliage: theme.applyFog(
                side > 0 ? theme.treeLight : theme.treeDark,
                base.depth,
              ),
              trunk: theme.applyFog(theme.shade(const Color(0xFF4E342E)), base.depth),
              sunSide: _sunSide,
              sway: math.sin(elapsed * 1.2 + tx) * h * 0.010,
            );
            return;
          }

          final trunkW = (h * 0.11).clamp(1.2, 6.0);
          _strokePaint
            ..color = theme.applyFog(theme.shade(const Color(0xFF4E342E)), base.depth)
            ..strokeWidth = trunkW
            ..strokeCap = StrokeCap.butt;
          canvas.drawLine(
            base.pt,
            Offset(base.pt.dx, base.pt.dy - h * 0.32),
            _strokePaint,
          );

          final foliageCol = theme.applyFog(
            side > 0 ? theme.treeLight : theme.treeDark,
            base.depth,
          );
          final foliage = Path()
            ..moveTo(top.pt.dx, top.pt.dy)
            ..lineTo(base.pt.dx - h * 0.34, base.pt.dy - h * 0.25)
            ..lineTo(base.pt.dx + h * 0.34, base.pt.dy - h * 0.25)
            ..close();
          _fillPaint.color = foliageCol;
          canvas.drawPath(foliage, _fillPaint);
        }));

        // Petits buissons naturels sur la berge (Équilibré / Ultra)
        if (quality != Regatta3DQuality.eco && ((tx / step).round() % 2 == 0)) {
          final bz = side * (_shoreZ + 2.4 + ((tx.abs() * 3) % 2));
          final bp = project(Vec3(tx + step * 0.45, bankTopY + 0.35, bz));
          if (bp != null && bp.depth < 160) {
            final r = (bp.scale * 0.72).clamp(2.2, 11.0);
            items.add(RenderItem3D(bp.depth, (canvas) {
              _fillPaint.color = theme.applyFog(theme.treeDark, bp.depth);
              canvas.drawCircle(bp.pt, r, _fillPaint);
              _fillPaint.color = theme.applyFog(theme.treeLight, bp.depth);
              canvas.drawCircle(bp.pt.translate(r * 0.32, -r * 0.14), r * 0.78, _fillPaint);
            }));
          }
        }
      }
    }

    _collectBirds(items);
  }

  void _collectBirds(List<RenderItem3D> items) {
    if (quality == Regatta3DQuality.eco || theme.isNight) return;
    final birdCount = quality == Regatta3DQuality.ultra ? 8 : 4;
    for (int i = 0; i < birdCount; i++) {
      final bx = camPos.x + 40 + ((i * 37 + elapsed * 7.5) % 160);
      final by = 11.0 + (i % 3) * 3.0 + math.sin(elapsed * 1.8 + i) * 0.9;
      final bz = -22.0 + (i * 13) % 44;
      final proj = project(Vec3(bx, by, bz));
      if (proj == null) continue;
      final span = (proj.scale * 0.7).clamp(4.0, 14.0);
      final flap = math.sin(elapsed * 7.5 + i) * span * 0.45;
      items.add(RenderItem3D(proj.depth, (canvas) {
        final p = Path()
          ..moveTo(proj.pt.dx - span, proj.pt.dy - flap)
          ..quadraticBezierTo(
              proj.pt.dx - span * 0.4, proj.pt.dy - span * 0.35, proj.pt.dx, proj.pt.dy)
          ..quadraticBezierTo(
              proj.pt.dx + span * 0.4, proj.pt.dy - span * 0.35, proj.pt.dx + span, proj.pt.dy - flap);
        canvas.drawPath(
          p,
          Paint()
            ..color = Colors.white.withOpacity(0.8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }));
    }
  }

  // ===========================================================================
  // 2. PARIS — LA SEINE (Quais, Haussmann, Tour Eiffel, Notre-Dame, Ponts, Péniches)
  // ===========================================================================

  void _collectParisScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 32.0 : 22.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 230;

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFFB5A996),
          capColor: const Color(0xFFD1C7B7),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFD57A),
        );

        // Immeubles Haussmanniens en retrait du quai
        final zBld = side * (_shoreZ + 4.8);
        final h = 15.0 + ((idx.abs() * 7 + (side > 0 ? 3 : 0)) % 7);
        _addBuilding3D(
          items,
          x: x + 0.8,
          zFront: zBld,
          side: side,
          lengthX: step - 1.6,
          depthZ: 10.0,
          heightY: h,
          frontColor: idx.isEven ? const Color(0xFFE7DEC9) : const Color(0xFFDDD1BA),
          sideColor: const Color(0xFFC4B79E),
          roofColor: const Color(0xFF435366), // Toit en zinc parisien
          seed: idx * 31 + (side > 0 ? 5 : 1),
          mansardRoof: true,
          archedWindows: true,
          hasBalconies: true,
        );

        // Arbre de quai parisien (platane) tous les 2 blocs
        if (idx % 2 != 0 && quality != Regatta3DQuality.eco) {
          _addRoundTree(items, x + step * 0.5, side * (_shoreZ + 2.2), 6.2);
        }

        // Péniche amarrée de temps en temps
        if ((idx + (side > 0 ? 1 : 0)) % 6 == 0 && quality != Regatta3DQuality.eco) {
          _addParisPeniche(items, x + 4, side * (_shoreZ - 1.6), side);
        }
      }
    }

    // Rythme dynamique : monuments majeurs en alternance tous les 160m dès 60m
    final firstMon = ((camPos.x - 40) / 160).floor() * 160 + 60;
    for (double mx = firstMon.toDouble(); mx <= camPos.x + 260; mx += 160) {
      if (mx < 40 || mx < camPos.x - 30) continue;
      final slot = ((mx - 60) / 160).round().abs() % 3;
      if (slot == 0) {
        final z = -(_shoreZ + 18.0);
        _landmark(items, () => _addEiffelTower(items, mx, z), (c, d) => _eiffelUltra(c, mx, z, d), replace: true);
      } else if (slot == 1) {
        final z = _shoreZ + 12.0;
        _landmark(items, () => _addNotreDame(items, mx, z), (c, d) => _notreDameUltra(c, mx, z, d));
      } else {
        final z = -(_shoreZ + 15.0);
        _landmark(items, () => _addArcDeTriomphe(items, mx, z, -1.0),
            (c, d) => _arcDeTriompheUltra(c, mx, z, -1.0, d));
      }
    }

    // Ponts parisiens tous les 240m (alternance Pont Neuf / Pont Alexandre III doré)
    final firstBridge = ((camPos.x - 20) / 240).ceil() * 240;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 240; bx += 240) {
      if (bx <= 40) continue;
      final bIdx = (bx / 240).round().abs();
      if (bIdx.isOdd) {
        _landmark(items, () => _addAlexandreIIIBridge(items, bx),
            (c, d) => _alexandreUltra(c, bx, _shoreZ + 2.0, d));
      } else {
        _landmark(
            items,
            () => _addParisBridge(items, bx),
            (c, d) => _bridgeUltra(c,
                x: bx, deckY: 7.4, halfW: _shoreZ + 2.0, rail: const Color(0xFFC9A648), depth: d, lamps: 6));
      }
    }

    _collectBirds(items);
  }

  void _addArcDeTriomphe(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 14, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      const stone = Color(0xFFE4D8C1);
      const stoneSide = Color(0xFFBEB097);
      const top = Color(0xFFD0C3AB);
      // Deux piliers massifs en 3D
      _drawBox3D(
        canvas,
        x0: x - 11,
        x1: x - 3.5,
        y0: 0,
        y1: 18,
        zFront: z,
        zBack: z + side * 8,
        side: side,
        frontColor: stone,
        sideColor: stoneSide,
        topColor: top,
      );
      _drawBox3D(
        canvas,
        x0: x + 3.5,
        x1: x + 11,
        y0: 0,
        y1: 18,
        zFront: z,
        zBack: z + side * 8,
        side: side,
        frontColor: stone,
        sideColor: stoneSide,
        topColor: top,
      );
      // Entablement supérieur + attique
      _drawBox3D(
        canvas,
        x0: x - 11.5,
        x1: x + 11.5,
        y0: 18,
        y1: 27,
        zFront: z - side * 0.3,
        zBack: z + side * 8.3,
        side: side,
        frontColor: stone,
        sideColor: stoneSide,
        topColor: top,
        strokeColor: Colors.black.withOpacity(0.18),
      );
      // Voûte sombre centrale
      final pL = project(Vec3(x - 3.5, 11, z - side * 0.1));
      final pR = project(Vec3(x + 3.5, 11, z - side * 0.1));
      final pTop = project(Vec3(x, 19.5, z - side * 0.1));
      if (pL != null && pR != null && pTop != null) {
        final arch = Path()
          ..moveTo(pL.pt.dx, pL.pt.dy)
          ..quadraticBezierTo(pTop.pt.dx, pTop.pt.dy, pR.pt.dx, pR.pt.dy)
          ..close();
        canvas.drawPath(arch, Paint()..color = theme.shade(const Color(0xFF3E3A34)));
      }
      if (theme.lightsOn) {
        final flame = project(Vec3(x, 1.2, z - side * 0.5));
        if (flame != null) {
          canvas.drawCircle(
            flame.pt,
            (flame.scale * 0.4).clamp(1.8, 4.5),
            Paint()..color = const Color(0xFFFFB300),
          );
        }
      }
    }));
  }

  void _addAlexandreIIIBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 5.2, -halfW));
    final pR = project(Vec3(x, 5.2, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final iron = theme.shade(const Color(0xFF4F5D6B));
      final gold = theme.shade(const Color(0xFFFFD54F));
      final stone = theme.shade(const Color(0xFFE5DAC4));

      // Grande arche métallique basse et élégante
      _drawQuad3D(
        canvas,
        Vec3(x - 1.8, 4.8, -halfW),
        Vec3(x - 1.8, 4.8, halfW),
        Vec3(x - 1.8, 6.1, halfW),
        Vec3(x - 1.8, 6.1, -halfW),
        iron,
      );
      _drawQuad3D(
        canvas,
        Vec3(x - 1.8, 5.9, -halfW),
        Vec3(x - 1.8, 5.9, halfW),
        Vec3(x - 1.8, 6.3, halfW),
        Vec3(x - 1.8, 6.3, -halfW),
        gold,
      );

      // 2 pylônes sculptés surmontés de Pégases dorés
      for (final pz in [-_shoreZ + 0.5, _shoreZ - 0.5]) {
        _drawBox3D(
          canvas,
          x0: x - 1.4,
          x1: x + 1.4,
          y0: 0,
          y1: 14.5,
          zFront: pz - 1.2,
          zBack: pz + 1.2,
          side: 1.0,
          frontColor: stone,
          sideColor: const Color(0xFFC2B59B),
          topColor: gold,
        );
        final topG = project(Vec3(x, 16.0, pz));
        if (topG != null) {
          canvas.drawCircle(
            topG.pt,
            (topG.scale * 0.85).clamp(2.8, 9.0),
            Paint()..color = gold,
          );
        }
      }

      if (theme.lightsOn) {
        for (int i = 1; i <= 4; i++) {
          final lz = -halfW + (i / 5.0) * (2 * halfW);
          final pl = project(Vec3(x, 7.6, lz));
          if (pl != null) {
            canvas.drawCircle(
              pl.pt,
              (pl.scale * 0.35).clamp(1.8, 4.5),
              Paint()..color = const Color(0xFFFFE082),
            );
          }
        }
      }
    }));
  }

  void _addRoundTree(List<RenderItem3D> items, double x, double z, double h) {
    final base = project(Vec3(x, 1.35, z));
    final top = project(Vec3(x, 1.35 + h, z));
    if (base == null || top == null) return;
    final pxH = (base.pt.dy - top.pt.dy).abs();
    if (pxH < 3) return;
    items.add(RenderItem3D(base.depth, (canvas) {
      if (_ultra && pxH > 12) {
        Ultra3DDetails.roundTree(
          canvas,
          base: base.pt,
          height: pxH,
          light: theme.applyFog(theme.treeLight, base.depth),
          dark: theme.applyFog(theme.treeDark, base.depth),
          trunk: theme.applyFog(theme.shade(const Color(0xFF5D4037)), base.depth),
          sunSide: _sunSide,
          sway: math.sin(elapsed * 1.3 + x) * pxH * 0.012,
        );
        return;
      }
      canvas.drawLine(
        base.pt,
        Offset(base.pt.dx, base.pt.dy - pxH * 0.48),
        Paint()
          ..color = theme.shade(const Color(0xFF5D4037))
          ..strokeWidth = (pxH * 0.10).clamp(1.2, 4.0),
      );
      canvas.drawCircle(
        Offset(base.pt.dx, base.pt.dy - pxH * 0.68),
        pxH * 0.34,
        Paint()..color = theme.treeLight,
      );
      canvas.drawCircle(
        Offset(base.pt.dx - pxH * 0.14, base.pt.dy - pxH * 0.62),
        pxH * 0.24,
        Paint()..color = theme.treeDark,
      );
    }));
  }

  void _addParisPeniche(List<RenderItem3D> items, double x, double z, double side) {
    final p = project(Vec3(x + 7, 0.8, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      // Coque sombre + cabine crème
      _drawQuad3D(
        canvas,
        Vec3(x, 0.05, z),
        Vec3(x + 14, 0.05, z),
        Vec3(x + 13.2, 1.15, z),
        Vec3(x + 0.8, 1.15, z),
        theme.shade(const Color(0xFF263238)),
      );
      _drawQuad3D(
        canvas,
        Vec3(x + 2.5, 1.15, z),
        Vec3(x + 11.5, 1.15, z),
        Vec3(x + 11.2, 2.35, z),
        Vec3(x + 2.8, 2.35, z),
        theme.shade(const Color(0xFFF5EFE0)),
      );
      if (theme.lightsOn) {
        for (int i = 0; i < 4; i++) {
          final wp = project(Vec3(x + 4.0 + i * 2.0, 1.75, z));
          if (wp != null) {
            canvas.drawCircle(
              wp.pt,
              (wp.scale * 0.18).clamp(1.3, 3.8),
              Paint()..color = const Color(0xFFFFD57A),
            );
          }
        }
      }
    }));
  }

  void _addEiffelTower(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 22, z));
    if (center == null) return;
    final ironCol = theme.isNight
        ? const Color(0xFFE0B45A) // Illumination dorée nocturne
        : theme.shade(const Color(0xFF6B5B4E));

    items.add(RenderItem3D(center.depth, (canvas) {
      final pL0 = project(Vec3(x - 10, 0, z));
      final pR0 = project(Vec3(x + 10, 0, z));
      final pL1 = project(Vec3(x - 6.2, 14, z));
      final pR1 = project(Vec3(x + 6.2, 14, z));
      final pL2 = project(Vec3(x - 3.6, 28, z));
      final pR2 = project(Vec3(x + 3.6, 28, z));
      final pTop = project(Vec3(x, 62, z));
      final pAnt = project(Vec3(x, 70, z));
      if (pL0 == null || pR0 == null || pL1 == null || pR1 == null || pL2 == null || pR2 == null || pTop == null) {
        return;
      }

      final stroke = Paint()
        ..color = ironCol
        ..style = PaintingStyle.stroke
        ..strokeWidth = (center.scale * 0.32).clamp(1.6, 5.5)
        ..strokeCap = StrokeCap.round;

      // Jambes galbées
      canvas.drawLine(pL0.pt, pL1.pt, stroke);
      canvas.drawLine(pR0.pt, pR1.pt, stroke);
      canvas.drawLine(pL1.pt, pL2.pt, stroke);
      canvas.drawLine(pR1.pt, pR2.pt, stroke);
      canvas.drawLine(pL2.pt, pTop.pt, stroke);
      canvas.drawLine(pR2.pt, pTop.pt, stroke);
      if (pAnt != null) {
        canvas.drawLine(
          pTop.pt,
          pAnt.pt,
          Paint()
            ..color = ironCol
            ..strokeWidth = (center.scale * 0.14).clamp(1.0, 2.5),
        );
      }

      // Plateformes 1er & 2e étages
      final deckPaint = Paint()
        ..color = ironCol
        ..strokeWidth = (center.scale * 0.45).clamp(2.2, 7.0);
      canvas.drawLine(pL1.pt, pR1.pt, deckPaint);
      canvas.drawLine(pL2.pt, pR2.pt, deckPaint);

      // Arche de base + croisillons de treillis métallique
      final arch = Path()
        ..moveTo(pL0.pt.dx + (pR0.pt.dx - pL0.pt.dx) * 0.2, pL0.pt.dy)
        ..quadraticBezierTo(
          (pL0.pt.dx + pR0.pt.dx) * 0.5,
          pL1.pt.dy + (pL0.pt.dy - pL1.pt.dy) * 0.25,
          pR0.pt.dx - (pR0.pt.dx - pL0.pt.dx) * 0.2,
          pR0.pt.dy,
        );
      canvas.drawPath(arch, stroke..strokeWidth = (center.scale * 0.22).clamp(1.2, 3.6));

      final truss = Paint()
        ..color = ironCol.withOpacity(0.85)
        ..strokeWidth = (center.scale * 0.12).clamp(0.8, 2.0);
      canvas.drawLine(pL1.pt, pR2.pt, truss);
      canvas.drawLine(pR1.pt, pL2.pt, truss);
      canvas.drawLine(pL2.pt, pTop.pt, truss);

      // Phare rotatif au sommet la nuit
      if (theme.lightsOn) {
        final beamAngle = math.sin(elapsed * 1.4) * 0.6;
        final beamLen = (center.scale * 16.0).clamp(24.0, 120.0);
        final beamPath = Path()
          ..moveTo(pTop.pt.dx, pTop.pt.dy)
          ..lineTo(pTop.pt.dx + math.cos(beamAngle) * beamLen,
              pTop.pt.dy - 8 + math.sin(beamAngle) * beamLen * 0.35)
          ..lineTo(pTop.pt.dx + math.cos(beamAngle) * beamLen,
              pTop.pt.dy + 8 + math.sin(beamAngle) * beamLen * 0.35)
          ..close();
        canvas.drawPath(
          beamPath,
          Paint()..color = const Color(0xFFFFF9C4).withOpacity(0.22),
        );
        canvas.drawCircle(
          pTop.pt,
          (center.scale * 0.55).clamp(2.5, 7.5),
          Paint()..color = const Color(0xFFFFF59D),
        );
      }
    }));
  }

  void _addNotreDame(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 14, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final stone = theme.shade(const Color(0xFFD8CEBC));
      final darkStone = theme.shade(const Color(0xFFAFA390));
      // Corps principal + 2 tours jumelles gothiques
      _drawQuad3D(canvas, Vec3(x - 10, 0, z), Vec3(x + 10, 0, z), Vec3(x + 10, 18, z), Vec3(x - 10, 18, z), stone);
      _drawQuad3D(canvas, Vec3(x - 10, 18, z), Vec3(x - 4, 18, z), Vec3(x - 4, 30, z), Vec3(x - 10, 30, z), stone, strokeColor: darkStone);
      _drawQuad3D(canvas, Vec3(x + 4, 18, z), Vec3(x + 10, 18, z), Vec3(x + 10, 30, z), Vec3(x + 4, 30, z), stone, strokeColor: darkStone);

      // Rosace centrale
      final rose = project(Vec3(x, 12.5, z - 0.1));
      if (rose != null) {
        final r = (rose.scale * 2.1).clamp(2.5, 11.0);
        canvas.drawCircle(
          rose.pt,
          r,
          Paint()..color = theme.lightsOn ? const Color(0xFFFFC107) : const Color(0xFF3949AB),
        );
      }
      // Flèche centrale
      final spireBase = project(Vec3(x, 18, z + 4));
      final spireTop = project(Vec3(x, 38, z + 4));
      if (spireBase != null && spireTop != null) {
        canvas.drawLine(
          spireBase.pt,
          spireTop.pt,
          Paint()
            ..color = theme.shade(const Color(0xFF37474F))
            ..strokeWidth = (spireBase.scale * 0.35).clamp(1.5, 4.5),
        );
      }
    }));
  }

  void _addParisBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 6.8, -halfW));
    final pR = project(Vec3(x, 6.8, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;
    items.add(RenderItem3D(depth, (canvas) {
      final stone = theme.shade(const Color(0xFFCEC3B0));
      final deckH = (pL.scale * 1.1).clamp(3.0, 14.0);
      // Tablier du pont
      canvas.drawLine(
        pL.pt,
        pR.pt,
        Paint()
          ..color = stone
          ..strokeWidth = deckH,
      );
      // Garde-corps doré (style Alexandre III)
      canvas.drawLine(
        pL.pt.translate(0, -deckH * 0.55),
        pR.pt.translate(0, -deckH * 0.55),
        Paint()
          ..color = theme.shade(const Color(0xFFC9A648), 1.05)
          ..strokeWidth = (deckH * 0.22).clamp(1.0, 3.0),
      );
      // Piliers latéraux sur les berges + réverbères sur le pont
      for (final zP in [-halfW, halfW]) {
        final b = project(Vec3(x, 0, zP));
        final t = project(Vec3(x, 8.8, zP));
        if (b != null && t != null) {
          canvas.drawLine(
            b.pt,
            t.pt,
            Paint()
              ..color = stone
              ..strokeWidth = (b.scale * 0.85).clamp(3.0, 12.0),
          );
          if (theme.lightsOn) {
            canvas.drawCircle(
              t.pt,
              (t.scale * 0.35).clamp(2.0, 5.5),
              Paint()..color = const Color(0xFFFFE082),
            );
          }
        }
      }
      if (theme.lightsOn) {
        for (int i = 1; i <= 5; i++) {
          final zL = -halfW + (2 * halfW) * (i / 6.0);
          final lp = project(Vec3(x, 7.9, zL));
          if (lp != null) {
            canvas.drawCircle(
              lp.pt,
              (lp.scale * 0.24).clamp(1.6, 4.5),
              Paint()..color = const Color(0xFFFFE082),
            );
          }
        }
      }
    }));
  }

  // ===========================================================================
  // 3. NEW YORK — HUDSON / EAST RIVER (Gratte-ciels, Statue Liberté, Brooklyn Bridge)
  // ===========================================================================

  void _collectNewYorkScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 34.0 : 24.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 240;

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFF5D6773),
          capColor: const Color(0xFF7B8591),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFE0F7FA),
        );

        final zBld = side * (_shoreZ + 5.5);
        final isGlass = (idx + (side > 0 ? 1 : 0)) % 3 != 0;
        final h = isGlass
            ? 24.0 + ((idx.abs() * 19 + (side > 0 ? 7 : 0)) % 28)
            : 14.0 + ((idx.abs() * 11) % 10);

        _addBuilding3D(
          items,
          x: x + 1.0,
          zFront: zBld,
          side: side,
          lengthX: step - 2.2,
          depthZ: 12.0,
          heightY: h,
          frontColor: isGlass
              ? (idx.isEven ? const Color(0xFF5E7E94) : const Color(0xFF4F6B80))
              : const Color(0xFF9C5B49), // Brick loft
          sideColor: isGlass ? const Color(0xFF395163) : const Color(0xFF754033),
          roofColor: const Color(0xFF2F3A45),
          seed: idx * 43 + (side > 0 ? 11 : 3),
          glassTower: isGlass,
          hasSetback: isGlass && h > 30,
          rooftopWaterTower: !isGlass && idx % 2 == 0,
        );
      }
    }

    // Monuments emblématiques de New York tous les ~165m dès 60m
    final firstMon = ((camPos.x - 40) / 165).floor() * 165 + 60;
    for (double mx = firstMon.toDouble(); mx <= camPos.x + 260; mx += 165) {
      if (mx < 40 || mx < camPos.x - 30) continue;
      final slot = ((mx - 60) / 165).round().abs() % 3;
      if (slot == 0) {
        final z = -(_shoreZ + 8.5);
        _landmark(items, () => _addStatueOfLiberty(items, mx, z), (c, d) => _libertyUltra(c, mx, z, d),
            replace: true);
      } else if (slot == 1) {
        final z = _shoreZ + 14.0;
        _landmark(items, () => _addEmpireState(items, mx, z), (c, d) => _empireStateUltra(c, mx, z, d));
      } else {
        final z = -(_shoreZ + 16.0);
        _landmark(items, () => _addOneWTC(items, mx, z, -1.0), (c, d) => _oneWtcUltra(c, mx, z, -1.0, d));
      }
    }

    // Ponts de New York tous les 260m (Brooklyn Bridge & Manhattan Bridge)
    final firstBridge = ((camPos.x - 20) / 260).ceil() * 260;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 260; bx += 260) {
      if (bx <= 50) continue;
      final bIdx = (bx / 260).round().abs();
      if (bIdx.isOdd) {
        _landmark(items, () => _addBrooklynBridge(items, bx), (c, d) => _brooklynUltra(c, bx, _shoreZ + 3.0, d));
      } else {
        _landmark(items, () => _addManhattanBridge(items, bx), (c, d) => _manhattanUltra(c, bx, _shoreZ + 2.0, d));
      }
    }

    _collectBirds(items);
  }

  void _addOneWTC(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 32, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      _drawBox3D(
        canvas,
        x0: x - 6.5,
        x1: x + 6.5,
        y0: 0,
        y1: 14,
        zFront: z,
        zBack: z + side * 12,
        side: side,
        frontColor: const Color(0xFF45637A),
        sideColor: const Color(0xFF2D4557),
        topColor: const Color(0xFF5C829E),
      );
      _drawBox3D(
        canvas,
        x0: x - 5.2,
        x1: x + 5.2,
        y0: 14,
        y1: 68,
        zFront: z + side * 1.0,
        zBack: z + side * 11.0,
        side: side,
        frontColor: const Color(0xFF7CB4D8),
        sideColor: const Color(0xFF4F82A6),
        topColor: const Color(0xFFB3E5FC),
      );
      final pBase = project(Vec3(x, 68, z + side * 6));
      final pTip = project(Vec3(x, 86, z + side * 6));
      if (pBase != null && pTip != null) {
        canvas.drawLine(
          pBase.pt,
          pTip.pt,
          Paint()
            ..color = theme.shade(const Color(0xFFE1F5FE))
            ..strokeWidth = (pBase.scale * 0.4).clamp(1.8, 4.0),
        );
        if (theme.lightsOn) {
          canvas.drawCircle(
            pTip.pt,
            (pTip.scale * 0.45).clamp(2.0, 5.5),
            Paint()..color = const Color(0xFF81D4FA),
          );
        }
      }
    }));
  }

  void _addManhattanBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 9.0, -halfW));
    final pR = project(Vec3(x, 9.0, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final blueSteel = theme.shade(const Color(0xFF3E6B94));
      _drawQuad3D(
        canvas,
        Vec3(x - 1.6, 8.2, -halfW),
        Vec3(x - 1.6, 8.2, halfW),
        Vec3(x - 1.6, 9.4, halfW),
        Vec3(x - 1.6, 9.4, -halfW),
        blueSteel,
      );
      final pz = _shoreZ * 0.58;
      for (final tz in [-pz, pz]) {
        _drawBox3D(
          canvas,
          x0: x - 1.4,
          x1: x + 1.4,
          y0: 0,
          y1: 31,
          zFront: tz - 1.3,
          zBack: tz + 1.3,
          side: 1.0,
          frontColor: const Color(0xFF3E6B94),
          sideColor: const Color(0xFF284966),
          topColor: const Color(0xFF5E8AB5),
        );
      }
      final pTopL = project(Vec3(x, 30.5, -pz));
      final pTopR = project(Vec3(x, 30.5, pz));
      final pMid = project(Vec3(x, 12.5, 0));
      if (pTopL != null && pTopR != null && pMid != null) {
        final cable = Path()
          ..moveTo(pTopL.pt.dx, pTopL.pt.dy)
          ..quadraticBezierTo(pMid.pt.dx, pMid.pt.dy, pTopR.pt.dx, pTopR.pt.dy);
        canvas.drawPath(
          cable,
          Paint()
            ..color = theme.lightsOn ? const Color(0xFF81D4FA) : blueSteel
            ..style = PaintingStyle.stroke
            ..strokeWidth = (pMid.scale * 0.25).clamp(1.4, 3.0),
        );
      }
    }));
  }

  void _addStatueOfLiberty(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 16, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final stone = theme.shade(const Color(0xFFC8BEB0));
      final copper = theme.shade(const Color(0xFF66B2A3));
      // Socle en granit
      _drawQuad3D(canvas, Vec3(x - 4.5, 0, z), Vec3(x + 4.5, 0, z), Vec3(x + 3.4, 10, z), Vec3(x - 3.4, 10, z), stone);
      // Robe drapée vert-de-gris
      _drawQuad3D(canvas, Vec3(x - 2.6, 10, z), Vec3(x + 2.6, 10, z), Vec3(x + 1.5, 22, z), Vec3(x - 1.5, 22, z), copper);

      final head = project(Vec3(x, 23.8, z));
      final shoulder = project(Vec3(x + 1.2, 20.5, z));
      final torch = project(Vec3(x + 2.8, 28.5, z));
      if (head != null) {
        final hr = (head.scale * 1.15).clamp(2.2, 8.5);
        canvas.drawCircle(head.pt, hr, Paint()..color = copper);
        // Couronne à pointes
        for (int i = -2; i <= 2; i++) {
          final ang = -math.pi * 0.5 + i * 0.35;
          canvas.drawLine(
            head.pt,
            Offset(head.pt.dx + math.cos(ang) * hr * 1.9, head.pt.dy + math.sin(ang) * hr * 1.9),
            Paint()
              ..color = copper
              ..strokeWidth = 1.4,
          );
        }
      }
      if (shoulder != null && torch != null) {
        canvas.drawLine(
          shoulder.pt,
          torch.pt,
          Paint()
            ..color = copper
            ..strokeWidth = (shoulder.scale * 0.55).clamp(1.6, 5.0),
        );
        // Flamme dorée du flambeau
        final fr = (torch.scale * 0.65).clamp(2.2, 7.5);
        canvas.drawCircle(
          torch.pt,
          fr * 2.2,
          Paint()..color = const Color(0xFFFFB300).withOpacity(theme.lightsOn ? 0.38 : 0.22),
        );
        canvas.drawCircle(torch.pt, fr, Paint()..color = const Color(0xFFFFD54F));
      }
    }));
  }

  void _addEmpireState(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 34, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final limestone = theme.shade(const Color(0xFFBDC5CE));
      _drawQuad3D(canvas, Vec3(x - 8, 0, z), Vec3(x + 8, 0, z), Vec3(x + 8, 36, z), Vec3(x - 8, 36, z), limestone);
      _drawQuad3D(canvas, Vec3(x - 5.2, 36, z), Vec3(x + 5.2, 36, z), Vec3(x + 5.2, 52, z), Vec3(x - 5.2, 52, z), limestone);
      _drawQuad3D(canvas, Vec3(x - 2.6, 52, z), Vec3(x + 2.6, 52, z), Vec3(x + 2.6, 62, z), Vec3(x - 2.6, 62, z),
          theme.lightsOn ? const Color(0xFFFFE082) : limestone);

      final spireB = project(Vec3(x, 62, z));
      final spireT = project(Vec3(x, 76, z));
      if (spireB != null && spireT != null) {
        canvas.drawLine(
          spireB.pt,
          spireT.pt,
          Paint()
            ..color = Colors.white70
            ..strokeWidth = (spireB.scale * 0.25).clamp(1.2, 3.5),
        );
        if (theme.lightsOn) {
          canvas.drawCircle(spireT.pt, 2.5, Paint()..color = Colors.redAccent);
        }
      }
    }));
  }

  void _addBrooklynBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 3.0;
    final pL = project(Vec3(x, 8.6, -halfW));
    final pR = project(Vec3(x, 8.6, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final stone = theme.shade(const Color(0xFF9E9484));
      final steel = theme.shade(const Color(0xFF455A64));
      final deckW = (pL.scale * 0.95).clamp(3.0, 12.0);
      // Tablier suspendu
      canvas.drawLine(
        pL.pt,
        pR.pt,
        Paint()
          ..color = steel
          ..strokeWidth = deckW,
      );

      // Pylônes néo-gothiques en pierre + câbles de suspension
      final towerZ = halfW * 0.72;
      final pTL = project(Vec3(x, 26.0, -towerZ));
      final pTR = project(Vec3(x, 26.0, towerZ));
      final pMid = project(Vec3(x, 10.2, 0));

      for (final zT in [-towerZ, towerZ]) {
        _drawQuad3D(
          canvas,
          Vec3(x - 1.5, 0, zT - 1.6),
          Vec3(x - 1.5, 0, zT + 1.6),
          Vec3(x - 1.5, 26.0, zT + 1.4),
          Vec3(x - 1.5, 26.0, zT - 1.4),
          stone,
        );
      }

      if (pTL != null && pTR != null && pMid != null) {
        final cablePaint = Paint()
          ..color = theme.lightsOn ? const Color(0xFFFFF3C4).withOpacity(0.8) : steel
          ..style = PaintingStyle.stroke
          ..strokeWidth = (pTL.scale * 0.16).clamp(1.0, 2.8);
        final catenary = Path()
          ..moveTo(pL.pt.dx, pL.pt.dy)
          ..quadraticBezierTo((pL.pt.dx + pTL.pt.dx) * 0.5, pL.pt.dy, pTL.pt.dx, pTL.pt.dy)
          ..quadraticBezierTo(pMid.pt.dx, pMid.pt.dy, pTR.pt.dx, pTR.pt.dy)
          ..quadraticBezierTo((pR.pt.dx + pTR.pt.dx) * 0.5, pR.pt.dy, pR.pt.dx, pR.pt.dy);
        canvas.drawPath(catenary, cablePaint);

        // Haubans verticaux / obliques
        if (quality != Regatta3DQuality.eco) {
          final stayPaint = Paint()
            ..color = steel.withOpacity(0.55)
            ..strokeWidth = 0.85;
          for (int i = 1; i <= 7; i++) {
            final t = i / 8.0;
            final sx = pTL.pt.dx + (pTR.pt.dx - pTL.pt.dx) * t;
            final deckY = pL.pt.dy + (pR.pt.dy - pL.pt.dy) * (0.14 + 0.72 * t);
            final sag = 4 * t * (1 - t);
            final cableY = (pTL.pt.dy * (1 - t) + pTR.pt.dy * t) * (1 - sag) + pMid.pt.dy * sag;
            canvas.drawLine(Offset(sx, cableY), Offset(sx, deckY), stayPaint);
          }
        }
      }
    }));
  }

  // ===========================================================================
  // 4. VENISE — GRAND CANAL (Palais colorés, Pali, Gondoles, Saint-Marc, Rialto)
  // ===========================================================================

  void _collectVeniceScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 28.0 : 20.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 225;

    const palazzoPalette = [
      Color(0xFFD98A6C), // Terre cuite
      Color(0xFFE3B878), // Ocre vénitien
      Color(0xFFC4635C), // Rouge vénitien
      Color(0xFFEBD9C3), // Pierre d'Istrie
      Color(0xFFD9A39E), // Rose pastel
    ];

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFFDAD4C8), // Pierre d'Istrie
          capColor: const Color(0xFFECE7DD),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFCA6B),
        );

        // Palais vénitien coloré au bord du canal
        final col = palazzoPalette[(idx.abs() + (side > 0 ? 2 : 0)) % palazzoPalette.length];
        final h = 12.5 + ((idx.abs() * 5 + (side > 0 ? 2 : 0)) % 6);
        _addBuilding3D(
          items,
          x: x + 0.4,
          zFront: side * (_shoreZ + 2.0),
          side: side,
          lengthX: step - 0.8,
          depthZ: 9.0,
          heightY: h,
          frontColor: col,
          sideColor: const Color(0xFF8C584C),
          roofColor: const Color(0xFFA64B38), // Tuiles terre cuite
          seed: idx * 29 + (side > 0 ? 9 : 2),
          gabledRoof: true,
          archedWindows: true,
          hasBalconies: true,
        );

        // Poteaux d'amarrage rayés (pali da casada)
        if (idx % 2 == 0) {
          _addVenicePole(items, x + 3.0, side * (_shoreZ - 1.2), idx.isEven);
        }

        // Gondole amarrée près de la berge
        if ((idx + (side > 0 ? 1 : 0)) % 4 == 0 && quality != Regatta3DQuality.eco) {
          _addGondola(items, x + 8.0, side * (_shoreZ - 2.0));
        }
      }
    }

    // Monuments de Venise tous les 155m dès 55m (Campanile & Palais des Doges)
    final firstMon = ((camPos.x - 40) / 155).floor() * 155 + 55;
    for (double sx = firstMon.toDouble(); sx <= camPos.x + 250; sx += 155) {
      if (sx < 40 || sx < camPos.x - 30) continue;
      final slot = ((sx - 55) / 155).round().abs() % 2;
      if (slot == 0) {
        final z = -(_shoreZ + 12.0);
        _landmark(items, () => _addSanMarcoCampanile(items, sx, z), (c, d) => _campanileUltra(c, sx, z, d));
      } else {
        final z = _shoreZ + 11.0;
        _landmark(items, () => _addDogesPalace(items, sx, z, 1.0), (c, d) => _dogesPalaceUltra(c, sx, z, 1.0, d));
      }
    }

    // Ponts de Venise tous les 230m (Rialto & Pont des Soupirs)
    final firstBridge = ((camPos.x - 20) / 230).ceil() * 230;
    for (double rx = firstBridge.toDouble(); rx <= camPos.x + 240; rx += 230) {
      if (rx <= 40) continue;
      final bIdx = (rx / 230).round().abs();
      if (bIdx.isOdd) {
        _landmark(items, () => _addRialtoBridge(items, rx), (c, d) => _rialtoUltra(c, rx, _shoreZ + 2.0, d));
      } else {
        _landmark(items, () => _addBridgeOfSighs(items, rx), (c, d) => _sighsUltra(c, rx, _shoreZ + 2.0, d));
      }
    }

    _collectBirds(items);
  }

  void _addDogesPalace(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 12, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      _drawBox3D(
        canvas,
        x0: x - 14,
        x1: x + 14,
        y0: 0,
        y1: 7.5,
        zFront: z,
        zBack: z + side * 12,
        side: side,
        frontColor: const Color(0xFFEDE8DF), // Loggia en pierre d'Istrie
        sideColor: const Color(0xFFC8C1B4),
        topColor: const Color(0xFFD6CFC2),
      );
      _drawBox3D(
        canvas,
        x0: x - 14,
        x1: x + 14,
        y0: 7.5,
        y1: 18,
        zFront: z,
        zBack: z + side * 12,
        side: side,
        frontColor: const Color(0xFFE8BEB5), // Marbre rose de Vérone
        sideColor: const Color(0xFFC2978E),
        topColor: const Color(0xFF8C97A2),
        strokeColor: Colors.black.withOpacity(0.15),
      );
      // Dômes de la basilique Saint-Marc à l'arrière-plan
      for (final dx in [-6.0, 0.0, 6.0]) {
        final dp = project(Vec3(x + dx, 18, z + side * 5));
        if (dp != null) {
          final dw = (dp.scale * 7.5).clamp(8.0, 34.0);
          canvas.drawArc(
            Rect.fromCenter(center: dp.pt, width: dw, height: dw * 0.85),
            math.pi,
            math.pi,
            true,
            Paint()..color = theme.shade(const Color(0xFF7D8B99)),
          );
        }
      }
    }));
  }

  void _addBridgeOfSighs(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pApex = project(Vec3(x, 8.2, 0));
    if (pApex == null) return;
    items.add(RenderItem3D(pApex.depth, (canvas) {
      const limestone = Color(0xFFF0ECE3);
      const shadowStone = Color(0xFFC9C3B8);
      // Pont couvert baroque blanc en pierre d'Istrie
      _drawBox3D(
        canvas,
        x0: x - 2.0,
        x1: x + 2.0,
        y0: 5.5,
        y1: 9.8,
        zFront: -halfW,
        zBack: halfW,
        side: 1.0,
        frontColor: limestone,
        sideColor: shadowStone,
        topColor: const Color(0xFF9C5444),
        strokeColor: Colors.black.withOpacity(0.16),
      );
      if (theme.lightsOn) {
        for (final lz in [-halfW * 0.45, 0.0, halfW * 0.45]) {
          final pl = project(Vec3(x - 2.05, 7.6, lz));
          if (pl != null) {
            canvas.drawCircle(
              pl.pt,
              (pl.scale * 0.35).clamp(1.6, 4.5),
              Paint()..color = const Color(0xFFFFD57A),
            );
          }
        }
      }
    }));
  }

  void _addVenicePole(List<RenderItem3D> items, double x, double z, bool isRed) {
    final pB = project(Vec3(x, 0, z));
    final pT = project(Vec3(x, 3.2, z));
    if (pB == null || pT == null) return;
    items.add(RenderItem3D(pB.depth, (canvas) {
      final w = (pB.scale * 0.24).clamp(1.6, 5.0);
      canvas.drawLine(
        pB.pt,
        pT.pt,
        Paint()
          ..color = theme.shade(isRed ? const Color(0xFFB71C1C) : const Color(0xFF1565C0))
          ..strokeWidth = w,
      );
      final mid = Offset.lerp(pB.pt, pT.pt, 0.5)!;
      canvas.drawLine(
        Offset.lerp(pB.pt, pT.pt, 0.35)!,
        Offset.lerp(pB.pt, pT.pt, 0.65)!,
        Paint()
          ..color = theme.shade(Colors.white)
          ..strokeWidth = w,
      );
      canvas.drawCircle(pT.pt, w * 0.6, Paint()..color = theme.shade(const Color(0xFFFFD54F)));
      // Petite ombre sur l'eau
      canvas.drawCircle(mid, 0.1, Paint()..color = Colors.transparent);
    }));
  }

  void _addGondola(List<RenderItem3D> items, double x, double z) {
    final pL = project(Vec3(x, 0.25, z));
    final pR = project(Vec3(x + 9.0, 0.25, z));
    final pBow = project(Vec3(x + 9.6, 1.35, z));
    final pStern = project(Vec3(x - 0.5, 1.0, z));
    if (pL == null || pR == null || pBow == null || pStern == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;
    items.add(RenderItem3D(depth, (canvas) {
      final hull = Path()
        ..moveTo(pStern.pt.dx, pStern.pt.dy)
        ..quadraticBezierTo((pL.pt.dx + pR.pt.dx) * 0.5, pL.pt.dy + (pL.scale * 0.35), pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pR.pt.dx, pR.pt.dy - (pR.scale * 0.18))
        ..lineTo(pL.pt.dx, pL.pt.dy - (pL.scale * 0.18))
        ..close();
      canvas.drawPath(hull, Paint()..color = const Color(0xFF12161E));
      // Fauteuil rouge vénitien + lanterne de proue
      final mid = Offset.lerp(pL.pt, pR.pt, 0.5)!;
      canvas.drawCircle(mid.translate(0, -2), (pL.scale * 0.32).clamp(1.8, 5.0),
          Paint()..color = theme.shade(const Color(0xFFC62828)));
      if (theme.lightsOn) {
        canvas.drawCircle(pBow.pt, (pBow.scale * 0.24).clamp(1.5, 4.2),
            Paint()..color = const Color(0xFFFFD57A));
      }
    }));
  }

  void _addSanMarcoCampanile(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 22, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final brick = theme.shade(const Color(0xFFB85D43));
      final marble = theme.shade(const Color(0xFFEFECE6));
      // Tour de briques
      _drawQuad3D(canvas, Vec3(x - 4.2, 0, z), Vec3(x + 4.2, 0, z), Vec3(x + 4.0, 32, z), Vec3(x - 4.0, 32, z), brick);
      // Beffroi en marbre blanc
      _drawQuad3D(canvas, Vec3(x - 4.2, 32, z), Vec3(x + 4.2, 32, z), Vec3(x + 4.2, 40, z), Vec3(x - 4.2, 40, z), marble);
      // Flèche pyramidale
      final pL = project(Vec3(x - 4.4, 40, z));
      final pR = project(Vec3(x + 4.4, 40, z));
      final pTop = project(Vec3(x, 54, z));
      if (pL != null && pR != null && pTop != null) {
        final spire = Path()
          ..moveTo(pL.pt.dx, pL.pt.dy)
          ..lineTo(pTop.pt.dx, pTop.pt.dy)
          ..lineTo(pR.pt.dx, pR.pt.dy)
          ..close();
        canvas.drawPath(spire, Paint()..color = theme.shade(const Color(0xFF9C4E3A)));
        canvas.drawCircle(pTop.pt, (pTop.scale * 0.4).clamp(1.8, 5.0),
            Paint()..color = const Color(0xFFFFD54F));
      }
    }));
  }

  void _addRialtoBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 4.2, -halfW));
    final pR = project(Vec3(x, 4.2, halfW));
    final pApex = project(Vec3(x, 9.2, 0));
    if (pL == null || pR == null || pApex == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final marble = theme.shade(const Color(0xFFEBE5DA));
      final archW = (pApex.scale * 1.4).clamp(4.0, 16.0);
      final arch = Path()
        ..moveTo(pL.pt.dx, pL.pt.dy)
        ..quadraticBezierTo(pApex.pt.dx, pApex.pt.dy - archW * 0.6, pR.pt.dx, pR.pt.dy);
      canvas.drawPath(
        arch,
        Paint()
          ..color = marble
          ..style = PaintingStyle.stroke
          ..strokeWidth = archW,
      );
      // Portique central du Rialto
      final portW = (pApex.scale * 5.2).clamp(12.0, 44.0);
      final portH = (pApex.scale * 2.8).clamp(7.0, 24.0);
      canvas.drawRect(
        Rect.fromCenter(center: pApex.pt.translate(0, -portH * 0.6), width: portW, height: portH),
        Paint()..color = marble,
      );
      if (theme.lightsOn) {
        canvas.drawCircle(
          pApex.pt.translate(0, -portH * 0.45),
          (pApex.scale * 0.45).clamp(2.0, 6.0),
          Paint()..color = const Color(0xFFFFD57A),
        );
      }
    }));
  }

  // ===========================================================================
  // 5. LE CAIRE — LE NIL (Corniche, Palmiers, Mosquées, Tour du Caire, Felouques)
  // ===========================================================================

  void _collectCairoScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 34.0 : 24.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 235;

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFFCBB089), // Grès chaud du Nil
          capColor: const Color(0xFFDFC7A0),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFC46B),
        );

        // Bâtiments ocre/sable du Caire
        final zBld = side * (_shoreZ + 6.0);
        final h = 11.5 + ((idx.abs() * 7 + (side > 0 ? 4 : 0)) % 9);
        _addBuilding3D(
          items,
          x: x + 1.4,
          zFront: zBld,
          side: side,
          lengthX: step - 3.0,
          depthZ: 9.5,
          heightY: h,
          frontColor: idx.isEven ? const Color(0xFFE0C39B) : const Color(0xFFD2B084),
          sideColor: const Color(0xFFAE8C63),
          roofColor: const Color(0xFFC29E70),
          seed: idx * 37 + (side > 0 ? 7 : 1),
          archedWindows: true,
          domedRoof: idx % 3 == 0,
        );

        // Palmiers-dattiers le long de la Corniche
        _addPalmTree(items, x + step * 0.5, side * (_shoreZ + 2.0), 8.2 + (idx.abs() % 3), side);

        // Felouque traditionnelle à voile latine blanche
        if ((idx + (side > 0 ? 2 : 0)) % 5 == 0 && quality != Regatta3DQuality.eco) {
          _addFelucca(items, x + 5.0, side * (_shoreZ - 2.2));
        }
      }
    }

    // Monuments du Caire tous les 160m dès 60m (Mosquée, Tour du Caire, Pyramides 3D)
    final firstMon = ((camPos.x - 40) / 160).floor() * 160 + 60;
    for (double mx = firstMon.toDouble(); mx <= camPos.x + 260; mx += 160) {
      if (mx < 40 || mx < camPos.x - 30) continue;
      final slot = ((mx - 60) / 160).round().abs() % 3;
      if (slot == 0) {
        final z = -(_shoreZ + 14.0);
        _landmark(items, () => _addCairoMosque(items, mx, z), (c, d) => _mosqueUltra(c, mx, z, d), replace: true);
      } else if (slot == 1) {
        final z = _shoreZ + 14.0;
        _landmark(items, () => _addCairoTower(items, mx, z), (c, d) => _cairoTowerUltra(c, mx, z, d));
      } else {
        final z = -(_shoreZ + 26.0);
        _landmark(items, () => _addGizaPyramids3D(items, mx, z, -1.0),
            (c, d) => _pyramidsUltra(c, mx, z, -1.0, d), replace: true);
      }
    }

    // Pont Qasr El Nil dédié avec ses lions en bronze (tous les 240m)
    final firstBridge = ((camPos.x - 20) / 240).ceil() * 240;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 250; bx += 240) {
      if (bx <= 50) continue;
      _landmark(items, () => _addQasrElNilBridge(items, bx), (c, d) => _qasrElNilUltra(c, bx, _shoreZ + 2.0, d));
    }

    _collectBirds(items);
  }

  void _addGizaPyramids3D(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 18, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      void drawPyr(double px, double pz, double baseHalf, double h) {
        final pFL = project(Vec3(px - baseHalf, 0, pz));
        final pFR = project(Vec3(px + baseHalf, 0, pz));
        final pBL = project(Vec3(px - baseHalf, 0, pz + side * baseHalf * 2));
        final pApex = project(Vec3(px, h, pz + side * baseHalf));
        if (pFL == null || pFR == null || pBL == null || pApex == null) return;

        final front = Path()
          ..moveTo(pFL.pt.dx, pFL.pt.dy)
          ..lineTo(pFR.pt.dx, pFR.pt.dy)
          ..lineTo(pApex.pt.dx, pApex.pt.dy)
          ..close();
        canvas.drawPath(
          front,
          Paint()..color = _faceShade(const Color(0xFFE0B97C), Vec3(0, 0.55, -side)),
        );

        final sideFace = Path()
          ..moveTo(pFL.pt.dx, pFL.pt.dy)
          ..lineTo(pBL.pt.dx, pBL.pt.dy)
          ..lineTo(pApex.pt.dx, pApex.pt.dy)
          ..close();
        canvas.drawPath(
          sideFace,
          Paint()..color = _faceShade(const Color(0xFFB38B50), const Vec3(-0.7, 0.55, 0)),
        );
      }

      drawPyr(x, z, 14, 28);
      drawPyr(x + 22, z + side * 6, 10, 21);
    }));
  }

  void _addQasrElNilBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 5.2, -halfW));
    final pR = project(Vec3(x, 5.2, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final sandStone = theme.shade(const Color(0xFFD5BE98));
      final bronze = theme.shade(const Color(0xFF5D4632));
      _drawQuad3D(
        canvas,
        Vec3(x - 1.8, 5.0, -halfW),
        Vec3(x - 1.8, 5.0, halfW),
        Vec3(x - 1.8, 6.2, halfW),
        Vec3(x - 1.8, 6.2, -halfW),
        sandStone,
      );
      // Piliers d'entrée avec lions en bronze sur socles
      for (final pz in [-_shoreZ + 0.4, _shoreZ - 0.4]) {
        _drawBox3D(
          canvas,
          x0: x - 1.5,
          x1: x + 1.5,
          y0: 0,
          y1: 9.2,
          zFront: pz - 1.1,
          zBack: pz + 1.1,
          side: 1.0,
          frontColor: const Color(0xFFD5BE98),
          sideColor: const Color(0xFFAE9772),
          topColor: const Color(0xFFE3CEA8),
        );
        // Silhouette de lion en bronze au sommet du socle
        _drawBox3D(
          canvas,
          x0: x - 1.0,
          x1: x + 1.0,
          y0: 9.2,
          y1: 11.4,
          zFront: pz - 0.8,
          zBack: pz + 0.8,
          side: 1.0,
          frontColor: bronze,
          sideColor: const Color(0xFF3E2D1E),
          topColor: bronze,
        );
      }
      if (theme.lightsOn) {
        for (int i = 1; i <= 5; i++) {
          final lz = -halfW + (i / 6.0) * (2 * halfW);
          final pl = project(Vec3(x, 7.2, lz));
          if (pl != null) {
            canvas.drawCircle(
              pl.pt,
              (pl.scale * 0.35).clamp(1.6, 4.5),
              Paint()..color = const Color(0xFFFFD57A),
            );
          }
        }
      }
    }));
  }

  void _addPalmTree(List<RenderItem3D> items, double x, double z, double h, double side) {
    final base = project(Vec3(x, 1.35, z));
    final top = project(Vec3(x + 0.6, 1.35 + h, z - side * 0.8));
    if (base == null || top == null) return;
    final pxH = (base.pt.dy - top.pt.dy).abs();
    if (pxH < 4) return;
    items.add(RenderItem3D(base.depth, (canvas) {
      // Tronc légèrement courbé
      final trunk = Path()
        ..moveTo(base.pt.dx, base.pt.dy)
        ..quadraticBezierTo(
          (base.pt.dx + top.pt.dx) * 0.5 + side * pxH * 0.08,
          (base.pt.dy + top.pt.dy) * 0.5,
          top.pt.dx,
          top.pt.dy,
        );
      canvas.drawPath(
        trunk,
        Paint()
          ..color = theme.shade(const Color(0xFF795548))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (pxH * 0.08).clamp(1.2, 4.0),
      );
      // Palmes rayonnantes
      final frondPaint = Paint()
        ..color = theme.shade(const Color(0xFF3E7A3B))
        ..style = PaintingStyle.stroke
        ..strokeWidth = (pxH * 0.055).clamp(1.0, 2.8)
        ..strokeCap = StrokeCap.round;
      final r = pxH * 0.34;
      for (int i = 0; i < 6; i++) {
        final ang = -math.pi * 0.95 + i * (math.pi * 0.95 / 5.0);
        final end = Offset(top.pt.dx + math.cos(ang) * r, top.pt.dy + math.sin(ang) * r * 0.65 + r * 0.25);
        final ctrl = Offset(top.pt.dx + math.cos(ang) * r * 0.55, top.pt.dy + math.sin(ang) * r * 0.9 - r * 0.15);
        final fp = Path()
          ..moveTo(top.pt.dx, top.pt.dy)
          ..quadraticBezierTo(ctrl.dx, ctrl.dy, end.dx, end.dy);
        canvas.drawPath(fp, frondPaint);
      }
      if (_ultra && pxH > 14) {
        final upper = Paint()
          ..color = theme.shade(const Color(0xFF66A64F))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (pxH * 0.030).clamp(0.8, 1.8)
          ..strokeCap = StrokeCap.round;
        for (int i = 0; i < 7; i++) {
          final ang = -math.pi + i * (math.pi / 6.0);
          final end = Offset(top.pt.dx + math.cos(ang) * r * 0.86, top.pt.dy + math.sin(ang) * r * 0.5 + r * 0.16);
          final fp = Path()
            ..moveTo(top.pt.dx, top.pt.dy)
            ..quadraticBezierTo(top.pt.dx + math.cos(ang) * r * 0.45, top.pt.dy + math.sin(ang) * r * 0.75 - r * 0.22, end.dx, end.dy);
          canvas.drawPath(fp, upper);
        }
        final nut = Paint()..color = theme.shade(const Color(0xFF6D4C2F));
        final nr = (pxH * 0.028).clamp(1.0, 3.2);
        canvas.drawCircle(top.pt.translate(-nr, nr * 0.8), nr, nut);
        canvas.drawCircle(top.pt.translate(nr, nr), nr, nut);
      }
    }));
  }

  void _addFelucca(List<RenderItem3D> items, double x, double z) {
    final pB = project(Vec3(x + 3.0, 0.3, z));
    final pL = project(Vec3(x, 0.4, z));
    final pR = project(Vec3(x + 6.5, 0.5, z));
    final pMast = project(Vec3(x + 3.2, 8.2, z));
    final pSailTip = project(Vec3(x + 7.2, 2.2, z));
    if (pB == null || pL == null || pR == null || pMast == null || pSailTip == null) return;
    items.add(RenderItem3D(pB.depth, (canvas) {
      // Coque en bois
      canvas.drawLine(
        pL.pt,
        pR.pt,
        Paint()
          ..color = theme.shade(const Color(0xFF5D4037))
          ..strokeWidth = (pB.scale * 0.55).clamp(2.2, 7.5)
          ..strokeCap = StrokeCap.round,
      );
      // Voile latine triangulaire blanche
      final sail = Path()
        ..moveTo(pB.pt.dx, pB.pt.dy - 2)
        ..lineTo(pMast.pt.dx, pMast.pt.dy)
        ..quadraticBezierTo(
          (pMast.pt.dx + pSailTip.pt.dx) * 0.5 + 3,
          (pMast.pt.dy + pSailTip.pt.dy) * 0.5,
          pSailTip.pt.dx,
          pSailTip.pt.dy,
        )
        ..close();
      canvas.drawPath(sail, Paint()..color = theme.shade(const Color(0xFFFDF8EE), 1.05));
    }));
  }

  void _addCairoMosque(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 14, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final sand = theme.shade(const Color(0xFFE3C89D));
      final domeCol = theme.shade(const Color(0xFFCBB18A));
      // Corps principal
      _drawQuad3D(canvas, Vec3(x - 12, 0, z), Vec3(x + 12, 0, z), Vec3(x + 12, 14, z), Vec3(x - 12, 14, z), sand);
      // Grand dôme central
      final domeBase = project(Vec3(x, 14, z));
      if (domeBase != null) {
        final dw = (domeBase.scale * 14.0).clamp(16.0, 72.0);
        final dh = (domeBase.scale * 11.0).clamp(12.0, 56.0);
        canvas.drawArc(
          Rect.fromCenter(center: domeBase.pt, width: dw, height: dh),
          math.pi,
          math.pi,
          true,
          Paint()..color = domeCol,
        );
      }
      // Deux minarets élancés
      for (final dx in [-11.0, 11.0]) {
        final mb = project(Vec3(x + dx, 0, z));
        final mt = project(Vec3(x + dx, 36, z));
        if (mb != null && mt != null) {
          canvas.drawLine(
            mb.pt,
            mt.pt,
            Paint()
              ..color = sand
              ..strokeWidth = (mb.scale * 1.1).clamp(2.4, 8.0),
          );
          if (theme.lightsOn) {
            canvas.drawCircle(mt.pt, (mt.scale * 0.35).clamp(1.8, 4.5),
                Paint()..color = const Color(0xFFFFD57A));
          }
        }
      }
    }));
  }

  void _addCairoTower(List<RenderItem3D> items, double x, double z) {
    final center = project(Vec3(x, 26, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final towerCol = theme.shade(const Color(0xFFD9C3A3));
      final latticeCol = theme.shade(const Color(0xFF7D674C));
      _drawQuad3D(canvas, Vec3(x - 3.2, 0, z), Vec3(x + 3.2, 0, z), Vec3(x + 2.8, 48, z), Vec3(x - 2.8, 48, z), towerCol);
      // Couronne évasée en fleur de lotus
      _drawQuad3D(canvas, Vec3(x - 2.8, 48, z), Vec3(x + 2.8, 48, z), Vec3(x + 4.4, 54, z), Vec3(x - 4.4, 54, z),
          theme.lightsOn ? const Color(0xFFFFD57A) : towerCol);
      // Treillis losange sur le fût
      for (double y = 6; y < 46; y += 8) {
        final pL = project(Vec3(x - 2.8, y, z - 0.1));
        final pR = project(Vec3(x + 2.8, y + 6, z - 0.1));
        if (pL != null && pR != null) {
          canvas.drawLine(pL.pt, pR.pt, Paint()..color = latticeCol..strokeWidth = 1.0);
        }
      }
    }));
  }

  // ===========================================================================
  // 6. LONDRES — LA TAMISE (Tower Bridge, Big Ben, London Eye, The Shard, Bus)
  // ===========================================================================

  void _collectLondonScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 34.0 : 24.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 235;

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFF7D8287), // Granit Embankment
          capColor: const Color(0xFFA2A7AC),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFD180),
        );

        final zBld = side * (_shoreZ + 6.2);
        final isModern = (idx.abs() + (side > 0 ? 1 : 0)) % 4 == 0;
        final h = isModern
            ? 24.0 + ((idx.abs() * 11) % 18)
            : 13.0 + ((idx.abs() * 7 + (side > 0 ? 2 : 0)) % 7);

        _addBuilding3D(
          items,
          x: x + 1.3,
          zFront: zBld,
          side: side,
          lengthX: step - 2.8,
          depthZ: 10.5,
          heightY: h,
          frontColor: isModern
              ? const Color(0xFF6B8A9E)
              : (idx.isEven ? const Color(0xFFA85442) : const Color(0xFFD8CCB8)),
          sideColor: isModern
              ? const Color(0xFF496678)
              : (idx.isEven ? const Color(0xFF833F32) : const Color(0xFFB3A692)),
          roofColor: isModern
              ? const Color(0xFF4F6C7F)
              : const Color(0xFF3E454E),
          seed: idx * 43 + (side > 0 ? 13 : 5),
          glassTower: isModern,
          hasSetback: isModern && h > 28,
          gabledRoof: !isModern && idx.isEven,
          mansardRoof: !isModern && idx.isOdd,
          hasBalconies: !isModern,
        );

        // Bus rouge à impériale sur les quais
        if ((idx + (side > 0 ? 1 : 0)) % 4 == 0 && quality != Regatta3DQuality.eco) {
          _addLondonBus(items, x + step * 0.45, side * (_shoreZ + 2.2), side);
        }

        // Bateau / clipper de la Tamise
        if ((idx + (side > 0 ? 3 : 0)) % 6 == 0 && quality != Regatta3DQuality.eco) {
          _addThamesBoat(items, x + 5.0, side * (_shoreZ - 2.2));
        }
      }
    }

    // Rythme dynamique : monuments majeurs tous les ~155 m dès 55 m
    final firstMon = ((camPos.x - 40) / 155).floor() * 155 + 55;
    for (double mx = firstMon.toDouble(); mx <= camPos.x + 260; mx += 155) {
      if (mx < 40 || mx < camPos.x - 30) continue;
      final slot = ((mx - 55) / 155).round().abs() % 3;
      if (slot == 0) {
        final z = -(_shoreZ + 14.0);
        _landmark(items, () => _addBigBen(items, mx, z, -1.0), (c, d) => _bigBenUltra(c, mx, z, -1.0, d));
      } else if (slot == 1) {
        final z = _shoreZ + 11.5;
        _landmark(items, () => _addLondonEye(items, mx, z), (c, d) => _londonEyeUltra(c, mx, z, d));
      } else {
        final z = -(_shoreZ + 17.0);
        _landmark(items, () => _addTheShard(items, mx, z, -1.0), (c, d) => _shardUltra(c, mx, z, -1.0, d));
      }
    }

    // Ponts de la Tamise tous les 240 m (alternance Tower Bridge & Westminster Bridge)
    final firstBridge = ((camPos.x - 20) / 240).ceil() * 240;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 250; bx += 240) {
      if (bx <= 40) continue;
      final bIdx = (bx / 240).round().abs();
      if (bIdx.isOdd) {
        _landmark(items, () => _addTowerBridge(items, bx), (c, d) => _towerBridgeUltra(c, bx, d));
      } else {
        _landmark(items, () => _addWestminsterBridge(items, bx),
            (c, d) => _westminsterUltra(c, bx, _shoreZ + 2.0, d));
      }
    }

    _collectBirds(items);
  }

  void _addLondonBus(List<RenderItem3D> items, double x, double z, double side) {
    final p = project(Vec3(x + 3.0, 2.0, z));
    if (p == null || p.depth > 150) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      _drawBox3D(
        canvas,
        x0: x,
        x1: x + 6.4,
        y0: 1.4,
        y1: 4.5,
        zFront: z,
        zBack: z + side * 1.9,
        side: side,
        frontColor: const Color(0xFFD32F2F),
        sideColor: const Color(0xFFB71C1C),
        topColor: const Color(0xFFE53935),
      );
      // Vitres du haut et du bas
      for (final wy in [2.4, 3.6]) {
        _drawQuad3D(
          canvas,
          Vec3(x + 0.5, wy, z - side * 0.04),
          Vec3(x + 5.9, wy, z - side * 0.04),
          Vec3(x + 5.9, wy + 0.65, z - side * 0.04),
          Vec3(x + 0.5, wy + 0.65, z - side * 0.04),
          theme.lightsOn ? const Color(0xFFFFE082) : const Color(0xFF1F2B38),
        );
      }
    }));
  }

  void _addThamesBoat(List<RenderItem3D> items, double x, double z) {
    final p = project(Vec3(x + 5.0, 1.0, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      _drawBox3D(
        canvas,
        x0: x,
        x1: x + 10.5,
        y0: 0.0,
        y1: 1.3,
        zFront: z - 1.2,
        zBack: z + 1.2,
        side: 1.0,
        frontColor: const Color(0xFF263238),
        sideColor: const Color(0xFF1A2226),
        topColor: const Color(0xFFCFD8DC),
      );
      _drawBox3D(
        canvas,
        x0: x + 2.0,
        x1: x + 8.5,
        y0: 1.3,
        y1: 2.7,
        zFront: z - 0.9,
        zBack: z + 0.9,
        side: 1.0,
        frontColor: const Color(0xFFF5F5F5),
        sideColor: const Color(0xFFDADADA),
        topColor: const Color(0xFFD32F2F),
      );
    }));
  }

  void _addBigBen(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 26, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      const stone = Color(0xFFD6BE96);
      const stoneSide = Color(0xFFA48D69);
      const roof = Color(0xFF33434E);
      const goldTrim = Color(0xFFD4AF37);

      // Aile du Palais de Westminster au pied de la tour
      _drawBox3D(
        canvas,
        x0: x - 18,
        x1: x - 4,
        y0: 0,
        y1: 15,
        zFront: z,
        zBack: z + side * 10,
        side: side,
        frontColor: stone,
        sideColor: stoneSide,
        topColor: roof,
        strokeColor: Colors.black.withOpacity(0.18),
      );
      // Nervures gothiques verticales sur le Palais de Westminster
      if (center.depth < 165) {
        final ribCol = theme.applyFog(_faceShade(const Color(0xFF9C8460), Vec3(0, 0, -side)), center.depth);
        _strokePaint
          ..color = ribCol.withOpacity(0.65)
          ..strokeWidth = (center.scale * 0.08).clamp(0.8, 2.0);
        for (double rx = x - 16.5; rx <= x - 5.5; rx += 2.2) {
          final pB = project(Vec3(rx, 1.5, z - side * 0.05));
          final pT = project(Vec3(rx, 14.5, z - side * 0.05));
          if (pB != null && pT != null) {
            canvas.drawLine(pB.pt, pT.pt, _strokePaint);
          }
        }
      }

      // Fût de la tour Elizabeth (Big Ben)
      _drawBox3D(
        canvas,
        x0: x - 4.5,
        x1: x + 4.5,
        y0: 0,
        y1: 42,
        zFront: z - side * 1.0,
        zBack: z + side * 8.0,
        side: side,
        frontColor: stone,
        sideColor: stoneSide,
        topColor: roof,
        strokeColor: Colors.black.withOpacity(0.20),
      );

      // Colonnettes / panneaux verticaux du fût
      if (center.depth < 175) {
        final panelCol = theme.applyFog(_faceShade(const Color(0xFF9A8360), Vec3(0, 0, -side)), center.depth);
        _strokePaint
          ..color = panelCol.withOpacity(0.55)
          ..strokeWidth = (center.scale * 0.09).clamp(0.8, 2.2);
        for (final px in [x - 2.6, x, x + 2.6]) {
          final pB = project(Vec3(px, 3.0, z - side * 1.05));
          final pT = project(Vec3(px, 41.0, z - side * 1.05));
          if (pB != null && pT != null) {
            canvas.drawLine(pB.pt, pT.pt, _strokePaint);
          }
        }
      }

      // Beffroi de l'horloge en saillie + corniche dorée
      _drawBox3D(
        canvas,
        x0: x - 5.1,
        x1: x + 5.1,
        y0: 42,
        y1: 52.5,
        zFront: z - side * 1.35,
        zBack: z + side * 8.35,
        side: side,
        frontColor: const Color(0xFFE2CCA4),
        sideColor: stoneSide,
        topColor: roof,
        strokeColor: Colors.black.withOpacity(0.18),
      );
      _drawQuad3D(
        canvas,
        Vec3(x - 5.2, 41.8, z - side * 1.45),
        Vec3(x + 5.2, 41.8, z - side * 1.45),
        Vec3(x + 5.2, 42.6, z - side * 1.45),
        Vec3(x - 5.2, 42.6, z - side * 1.45),
        _faceShade(goldTrim, Vec3(0, 0, -side)),
      );

      // Cadran lumineux de Big Ben avec aiguilles et bordure dorée
      final dial = project(Vec3(x, 47.2, z - side * 1.42));
      if (dial != null) {
        final r = (dial.scale * 2.9).clamp(4.0, 23.0);
        _fillPaint.color = theme.applyFog(
          theme.lightsOn ? const Color(0xFFFFF0B8) : const Color(0xFFFFF9E6),
          dial.depth,
        );
        canvas.drawCircle(dial.pt, r, _fillPaint);
        _strokePaint
          ..color = theme.applyFog(const Color(0xFFB8860B), dial.depth)
          ..strokeWidth = (r * 0.14).clamp(1.2, 2.6);
        canvas.drawCircle(dial.pt, r, _strokePaint);

        // Aiguilles de l'horloge (lisibles de près)
        if (r >= 6.0) {
          _strokePaint
            ..color = const Color(0xFF1E293B)
            ..strokeWidth = (r * 0.11).clamp(1.0, 2.0)
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(dial.pt, dial.pt.translate(0, -r * 0.62), _strokePaint);
          canvas.drawLine(dial.pt, dial.pt.translate(r * 0.44, -r * 0.18), _strokePaint);
        }
      }

      // Flèche pyramidale néo-gothique facettée + épi doré
      final pFL = project(Vec3(x - 5.1, 52.5, z - side * 1.35));
      final pFR = project(Vec3(x + 5.1, 52.5, z - side * 1.35));
      final pBL = project(Vec3(x - 5.1, 52.5, z + side * 8.35));
      final pTop = project(Vec3(x, 69.0, z + side * 3.5));
      final pFinial = project(Vec3(x, 73.0, z + side * 3.5));
      if (pFL != null && pFR != null && pBL != null && pTop != null) {
        _quadPath
          ..reset()
          ..moveTo(pFL.pt.dx, pFL.pt.dy)
          ..lineTo(pFR.pt.dx, pFR.pt.dy)
          ..lineTo(pTop.pt.dx, pTop.pt.dy)
          ..close();
        _fillPaint.color = theme.applyFog(_faceShade(roof, Vec3(0, 0.5, -side)), center.depth);
        canvas.drawPath(_quadPath, _fillPaint);

        _quadPath
          ..reset()
          ..moveTo(pFL.pt.dx, pFL.pt.dy)
          ..lineTo(pBL.pt.dx, pBL.pt.dy)
          ..lineTo(pTop.pt.dx, pTop.pt.dy)
          ..close();
        _fillPaint.color = theme.applyFog(_faceShade(roof, const Vec3(-0.7, 0.5, 0)), center.depth);
        canvas.drawPath(_quadPath, _fillPaint);

        if (pFinial != null) {
          _strokePaint
            ..color = theme.applyFog(goldTrim, center.depth)
            ..strokeWidth = (pTop.scale * 0.18).clamp(1.2, 2.8);
          canvas.drawLine(pTop.pt, pFinial.pt, _strokePaint);
        }
      }
    }));
  }

  void _addLondonEye(List<RenderItem3D> items, double x, double z) {
    final hub = project(Vec3(x, 27, z));
    if (hub == null) return;
    items.add(RenderItem3D(hub.depth, (canvas) {
      final pBaseL = project(Vec3(x - 10.5, 0, z));
      final pBaseR = project(Vec3(x + 10.5, 0, z));
      final pBraceL = project(Vec3(x - 5.2, 13.5, z));
      final pBraceR = project(Vec3(x + 5.2, 13.5, z));
      final pRimTop = project(Vec3(x, 49.5, z));
      if (pBaseL == null || pBaseR == null || pRimTop == null) return;

      final radius = (hub.pt.dy - pRimTop.pt.dy).abs().clamp(14.0, 145.0);
      final legCol = theme.applyFog(_faceShade(const Color(0xFFB0BEC5), const Vec3(0, 0.4, -1)), hub.depth);
      _strokePaint
        ..color = legCol
        ..strokeWidth = (hub.scale * 0.42).clamp(1.8, 4.8)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pBaseL.pt, hub.pt, _strokePaint);
      canvas.drawLine(pBaseR.pt, hub.pt, _strokePaint);
      if (pBraceL != null && pBraceR != null) {
        _strokePaint.strokeWidth = (hub.scale * 0.22).clamp(1.0, 2.6);
        canvas.drawLine(pBraceL.pt, pBraceR.pt, _strokePaint);
      }

      final rimColor = theme.applyFog(
        theme.lightsOn
            ? const Color(0xFF40C4FF)
            : _faceShade(const Color(0xFFECEFF1), const Vec3(0, 0.6, -0.8), 1.08),
        hub.depth,
      );

      // Double anneau structurel (jante extérieure + anneau intérieur en treillis)
      final wheelRect = Rect.fromCenter(
        center: hub.pt,
        width: radius * 1.78,
        height: radius * 2.0,
      );
      final innerRect = Rect.fromCenter(
        center: hub.pt,
        width: radius * 1.62,
        height: radius * 1.82,
      );
      _strokePaint
        ..color = rimColor
        ..strokeWidth = (hub.scale * 0.34).clamp(1.8, 4.4);
      canvas.drawOval(wheelRect, _strokePaint);
      _strokePaint
        ..color = rimColor.withOpacity(0.72)
        ..strokeWidth = (hub.scale * 0.16).clamp(1.0, 2.4);
      canvas.drawOval(innerRect, _strokePaint);

      // Moyeu central
      _fillPaint.color = rimColor;
      canvas.drawCircle(hub.pt, (hub.scale * 0.55).clamp(2.0, 5.5), _fillPaint);

      // Câbles rayonnants fins et capsules vitrées ovales en rotation lente
      final capCount = quality == Regatta3DQuality.eco
          ? 12
          : (quality == Regatta3DQuality.ultra ? 24 : 18);
      final rot = elapsed * 0.14;
      final podW = (hub.scale * 0.72).clamp(2.6, 8.2);
      final podH = (podW * 0.62).clamp(1.8, 5.2);

      for (int i = 0; i < capCount; i++) {
        final a = rot + i * (math.pi * 2 / capCount);
        final cosA = math.cos(a);
        final sinA = math.sin(a);
        final px = hub.pt.dx + cosA * radius * 0.89;
        final py = hub.pt.dy + sinA * radius;
        final podPt = Offset(px, py);

        _strokePaint
          ..color = rimColor.withOpacity(0.45)
          ..strokeWidth = 0.85;
        canvas.drawLine(hub.pt, podPt, _strokePaint);

        final podColor = theme.lightsOn
            ? (i.isEven ? const Color(0xFFFF4081) : const Color(0xFFFFD54F))
            : theme.applyFog(Color.lerp(Colors.white, theme.skyHorizon, 0.35)!, hub.depth);
        _fillPaint.color = podColor;
        canvas.drawOval(
          Rect.fromCenter(center: podPt, width: podW, height: podH),
          _fillPaint,
        );
        if (!theme.isNight && podW >= 4.0) {
          _strokePaint
            ..color = const Color(0xFF455A64).withOpacity(0.55)
            ..strokeWidth = 0.7;
          canvas.drawOval(
            Rect.fromCenter(center: podPt, width: podW, height: podH),
            _strokePaint,
          );
        }
      }
    }));
  }

  void _addTheShard(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 34, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      final pFL = project(Vec3(x - 9.2, 0, z));
      final pFR = project(Vec3(x + 9.2, 0, z));
      final pBL = project(Vec3(x - 9.2, 0, z + side * 14));
      final pTopL = project(Vec3(x - 1.1, 76, z + side * 7));
      final pTopR = project(Vec3(x + 1.3, 73.5, z + side * 7));
      final pCrown = project(Vec3(x, 79, z + side * 7));
      if (pFL == null || pFR == null || pBL == null || pTopL == null || pTopR == null) return;

      final frontGlass = theme.applyFog(
        _faceShade(Color.lerp(const Color(0xFF6BA3C4), theme.skyHorizon, 0.25)!, Vec3(0, 0.25, -side), 1.06),
        center.depth,
      );
      final sideGlass = theme.applyFog(
        _faceShade(const Color(0xFF3D6E8C), const Vec3(-0.85, 0.25, 0)),
        center.depth,
      );

      _quadPath
        ..reset()
        ..moveTo(pFL.pt.dx, pFL.pt.dy)
        ..lineTo(pFR.pt.dx, pFR.pt.dy)
        ..lineTo(pTopR.pt.dx, pTopR.pt.dy)
        ..lineTo(pTopL.pt.dx, pTopL.pt.dy)
        ..close();
      _fillPaint.color = frontGlass;
      canvas.drawPath(_quadPath, _fillPaint);

      _quadPath
        ..reset()
        ..moveTo(pFL.pt.dx, pFL.pt.dy)
        ..lineTo(pBL.pt.dx, pBL.pt.dy)
        ..lineTo(pTopL.pt.dx, pTopL.pt.dy)
        ..close();
      _fillPaint.color = sideGlass;
      canvas.drawPath(_quadPath, _fillPaint);

      // Reflets verticaux des facettes de verre
      _strokePaint
        ..color = Colors.white.withOpacity(theme.isNight ? 0.16 : 0.32)
        ..strokeWidth = 0.9;
      canvas.drawLine(
        Offset.lerp(pFL.pt, pFR.pt, 0.35)!,
        Offset.lerp(pTopL.pt, pTopR.pt, 0.35)!,
        _strokePaint,
      );
      canvas.drawLine(
        Offset.lerp(pFL.pt, pFR.pt, 0.68)!,
        Offset.lerp(pTopL.pt, pTopR.pt, 0.68)!,
        _strokePaint,
      );

      if (theme.lightsOn && pCrown != null) {
        _fillPaint.color = const Color(0xFFB3E5FC);
        canvas.drawCircle(pCrown.pt, (pCrown.scale * 0.45).clamp(2.0, 5.0), _fillPaint);
      }
    }));
  }

  void _addTowerBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pCenter = project(Vec3(x, 12.0, 0));
    if (pCenter == null) return;

    items.add(RenderItem3D(pCenter.depth, (canvas) {
      const stone = Color(0xFFD8C7A8);
      const stoneSide = Color(0xFFA39072);
      const slateRoof = Color(0xFF394957);
      const towerBlue = Color(0xFF2874A6);
      const towerGold = Color(0xFFD4AF37);
      final bridgeBlue = theme.applyFog(_faceShade(towerBlue, const Vec3(-0.6, 0.4, 0), 1.04), pCenter.depth);

      // Tablier principal bleu & frise dorée + garde-corps fin
      _drawQuad3D(
        canvas,
        Vec3(x - 2.2, 6.2, -halfW),
        Vec3(x - 2.2, 6.2, halfW),
        Vec3(x + 2.2, 6.2, halfW),
        Vec3(x + 2.2, 6.2, -halfW),
        _faceShade(towerBlue, const Vec3(0, 1, 0)),
      );
      _drawQuad3D(
        canvas,
        Vec3(x - 2.2, 5.45, -halfW),
        Vec3(x - 2.2, 5.45, halfW),
        Vec3(x - 2.2, 6.2, halfW),
        Vec3(x - 2.2, 6.2, -halfW),
        _faceShade(towerGold, const Vec3(-1, 0, 0), 1.05),
      );
      // Garde-corps supérieur du tablier
      final pRailL = project(Vec3(x - 2.2, 7.0, -halfW));
      final pRailR = project(Vec3(x - 2.2, 7.0, halfW));
      if (pRailL != null && pRailR != null) {
        _strokePaint
          ..color = bridgeBlue
          ..strokeWidth = (pCenter.scale * 0.14).clamp(1.0, 2.4);
        canvas.drawLine(pRailL.pt, pRailR.pt, _strokePaint);
      }

      // Deux hautes tours néo-gothiques dans le chenal + piles en pierre
      final towerZ = _shoreZ * 0.48;
      for (final tz in [-towerZ, towerZ]) {
        // Pile en granit à fleur d'eau
        _drawBox3D(
          canvas,
          x0: x - 3.6,
          x1: x + 3.6,
          y0: -0.2,
          y1: 5.5,
          zFront: tz - 3.0,
          zBack: tz + 3.0,
          side: 1.0,
          frontColor: const Color(0xFF9EA3A8),
          sideColor: const Color(0xFF7B8085),
          topColor: const Color(0xFFB8BDC2),
        );

        // Corps principal de la tour
        _drawBox3D(
          canvas,
          x0: x - 2.6,
          x1: x + 2.6,
          y0: 5.5,
          y1: 24.0,
          zFront: tz - 2.4,
          zBack: tz + 2.4,
          side: 1.0,
          frontColor: stone,
          sideColor: stoneSide,
          topColor: slateRoof,
          strokeColor: Colors.black.withOpacity(0.18),
        );

        // Fenêtres ogivales & bandeaux horizontaux sur la tour
        if (pCenter.depth < 175) {
          for (final wy in [10.0, 15.0, 19.5]) {
            _drawQuad3D(
              canvas,
              Vec3(x - 2.66, wy, tz - 1.1),
              Vec3(x - 2.66, wy, tz + 1.1),
              Vec3(x - 2.66, wy + 2.4, tz + 1.1),
              Vec3(x - 2.66, wy + 2.4, tz - 1.1),
              theme.lightsOn ? const Color(0xFFFFE082) : const Color(0xFF1F2D3A),
            );
          }
          // Corniche néo-gothique sous le toit
          _drawBox3D(
            canvas,
            x0: x - 2.9,
            x1: x + 2.9,
            y0: 23.4,
            y1: 24.3,
            zFront: tz - 2.7,
            zBack: tz + 2.7,
            side: 1.0,
            frontColor: const Color(0xFFE6D7BC),
            sideColor: stone,
            topColor: slateRoof,
          );
        }

        // Toit pyramidal ardoise facetté + flèche centrale
        final pL = project(Vec3(x - 2.7, 24.3, tz - 2.5));
        final pR = project(Vec3(x + 2.7, 24.3, tz - 2.5));
        final pBL = project(Vec3(x - 2.7, 24.3, tz + 2.5));
        final pTop = project(Vec3(x, 32.0, tz));
        if (pL != null && pR != null && pBL != null && pTop != null) {
          _quadPath
            ..reset()
            ..moveTo(pL.pt.dx, pL.pt.dy)
            ..lineTo(pR.pt.dx, pR.pt.dy)
            ..lineTo(pTop.pt.dx, pTop.pt.dy)
            ..close();
          _fillPaint.color = theme.applyFog(_faceShade(slateRoof, const Vec3(0, 0.6, -0.8)), pCenter.depth);
          canvas.drawPath(_quadPath, _fillPaint);

          _quadPath
            ..reset()
            ..moveTo(pL.pt.dx, pL.pt.dy)
            ..lineTo(pBL.pt.dx, pBL.pt.dy)
            ..lineTo(pTop.pt.dx, pTop.pt.dy)
            ..close();
          _fillPaint.color = theme.applyFog(_faceShade(slateRoof, const Vec3(-0.8, 0.6, 0)), pCenter.depth);
          canvas.drawPath(_quadPath, _fillPaint);
        }

        // Chaînes de suspension en chaînette + suspentes verticales jusqu'au tablier
        final shoreZ = tz > 0 ? halfW : -halfW;
        final pTowerTop = project(Vec3(x - 1.8, 21.2, tz));
        final pShore = project(Vec3(x - 1.8, 6.4, shoreZ));
        if (pTowerTop != null && pShore != null) {
          final ctrl = Offset(
            (pTowerTop.pt.dx + pShore.pt.dx) * 0.5,
            (pTowerTop.pt.dy + pShore.pt.dy) * 0.5 + (pCenter.scale * 2.2).clamp(6.0, 22.0),
          );
          _quadPath
            ..reset()
            ..moveTo(pTowerTop.pt.dx, pTowerTop.pt.dy)
            ..quadraticBezierTo(ctrl.dx, ctrl.dy, pShore.pt.dx, pShore.pt.dy);
          _strokePaint
            ..color = bridgeBlue
            ..strokeWidth = (pCenter.scale * 0.24).clamp(1.3, 3.2)
            ..strokeCap = StrokeCap.round;
          canvas.drawPath(_quadPath, _strokePaint);

          // Suspentes verticales fines entre le câble et le tablier
          if (pCenter.depth < 165 && quality != Regatta3DQuality.eco) {
            _strokePaint
              ..color = bridgeBlue.withOpacity(0.72)
              ..strokeWidth = (pCenter.scale * 0.08).clamp(0.7, 1.5);
            const rodCount = 5;
            for (int r = 1; r < rodCount; r++) {
              final t = r / rodCount;
              final zRod = tz + (shoreZ - tz) * t;
              // Courbe parabolique en Y pour l'accroche sur le câble
              final yCable = 21.2 * (1 - t) + 6.4 * t - 4.0 * t * (1 - t) * 4.2;
              final pRodTop = project(Vec3(x - 1.8, yCable, zRod));
              final pRodBot = project(Vec3(x - 1.8, 6.4, zRod));
              if (pRodTop != null && pRodBot != null) {
                canvas.drawLine(pRodTop.pt, pRodBot.pt, _strokePaint);
              }
            }
          }
        }
      }

      // Doubles passerelles piétonnes hautes entre les 2 tours + croisillons métalliques
      for (final wy in [20.4, 22.3]) {
        _drawQuad3D(
          canvas,
          Vec3(x - 1.3, wy, -towerZ),
          Vec3(x - 1.3, wy, towerZ),
          Vec3(x - 1.3, wy + 1.0, towerZ),
          Vec3(x - 1.3, wy + 1.0, -towerZ),
          _faceShade(towerBlue, const Vec3(-1, 0, 0), 1.08),
          strokeColor: Colors.white.withOpacity(0.32),
          strokeWidth: 0.7,
        );
      }
      if (pCenter.depth < 155 && quality != Regatta3DQuality.eco) {
        _strokePaint
          ..color = theme.applyFog(Colors.white.withOpacity(0.45), pCenter.depth)
          ..strokeWidth = 0.8;
        const trussSteps = 6;
        for (int t = 0; t < trussSteps; t++) {
          final z0 = -towerZ + (2 * towerZ) * (t / trussSteps);
          final z1 = -towerZ + (2 * towerZ) * ((t + 1) / trussSteps);
          final pA = project(Vec3(x - 1.35, 20.4, z0));
          final pB = project(Vec3(x - 1.35, 23.3, z1));
          if (pA != null && pB != null) {
            canvas.drawLine(pA.pt, pB.pt, _strokePaint);
          }
        }
      }

      if (theme.lightsOn) {
        for (final tz in [-towerZ, 0.0, towerZ]) {
          final pl = project(Vec3(x, 7.6, tz));
          if (pl != null) {
            _fillPaint.color = const Color(0xFFFFD57A).withOpacity(0.28);
            canvas.drawCircle(pl.pt, (pl.scale * 0.95).clamp(4.0, 10.0), _fillPaint);
            _fillPaint.color = const Color(0xFFFFD57A);
            canvas.drawCircle(pl.pt, (pl.scale * 0.42).clamp(2.0, 4.8), _fillPaint);
          }
        }
      }
    }));
  }

  void _addWestminsterBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 5.2, -halfW));
    final pR = project(Vec3(x, 5.2, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final green = theme.shade(const Color(0xFF1F6B4E));
      final gold = theme.shade(const Color(0xFFD4AF37));
      _drawQuad3D(
        canvas,
        Vec3(x - 1.6, 4.8, -halfW),
        Vec3(x - 1.6, 4.8, halfW),
        Vec3(x - 1.6, 5.9, halfW),
        Vec3(x - 1.6, 5.9, -halfW),
        green,
      );
      // 3 arches vertes sur piles
      for (int a = 0; a < 3; a++) {
        final z0 = -halfW + (a / 3.0) * (2 * halfW);
        final z1 = -halfW + ((a + 1) / 3.0) * (2 * halfW);
        final pA = project(Vec3(x, 1.0, z0));
        final pB = project(Vec3(x, 1.0, z1));
        final pM = project(Vec3(x, 4.9, (z0 + z1) * 0.5));
        if (pA != null && pB != null && pM != null) {
          final arch = Path()
            ..moveTo(pA.pt.dx, pA.pt.dy)
            ..quadraticBezierTo(pM.pt.dx, pM.pt.dy, pB.pt.dx, pB.pt.dy);
          canvas.drawPath(
            arch,
            Paint()
              ..color = green
              ..style = PaintingStyle.stroke
              ..strokeWidth = (pM.scale * 0.5).clamp(2.0, 6.0),
          );
        }
      }
      if (theme.lightsOn) {
        for (int i = 0; i <= 4; i++) {
          final lz = -halfW + (i / 4.0) * (2 * halfW);
          final pl = project(Vec3(x, 6.8, lz));
          if (pl != null) {
            canvas.drawCircle(pl.pt, (pl.scale * 0.35).clamp(1.6, 4.5), Paint()..color = gold);
          }
        }
      }
    }));
  }

  // ===========================================================================
  // 7. ISTANBUL — LE BOSPHORE (Pont du Bosphore, Ste-Sophie, Galata, Kız Kulesi)
  // ===========================================================================

  void _collectIstanbulScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 34.0 : 24.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 235;

    const yaliColors = [
      Color(0xFFD99A7E), // Rose ottoman
      Color(0xFFE6D6BC), // Crème
      Color(0xFF7FA3B8), // Bleu Bosphore
      Color(0xFFA94A4A), // Bordeaux yalı
      Color(0xFF9EB39C), // Vert sauge
    ];

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFFC2B7A3),
          capColor: const Color(0xFFDDD3C0),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFCC70),
        );

        final zBld = side * (_shoreZ + 6.0);
        final h = 11.0 + ((idx.abs() * 7 + (side > 0 ? 3 : 0)) % 8);
        final baseCol = yaliColors[(idx.abs() + (side > 0 ? 2 : 0)) % yaliColors.length];

        _addBuilding3D(
          items,
          x: x + 1.3,
          zFront: zBld,
          side: side,
          lengthX: step - 2.8,
          depthZ: 9.8,
          heightY: h,
          frontColor: baseCol,
          sideColor: Color.lerp(baseCol, Colors.black, 0.22)!,
          roofColor: const Color(0xFF9E5342), // Tuiles terre cuite
          seed: idx * 47 + (side > 0 ? 9 : 2),
          gabledRoof: idx % 3 != 0,
          domedRoof: idx % 3 == 0,
          archedWindows: true,
          hasBalconies: true,
        );

        // Cyprès méditerranéens sur les rives
        if (idx % 2 == 0) {
          _addCypressTree(items, x + step * 0.5, side * (_shoreZ + 2.0), 9.0 + (idx.abs() % 4));
        }

        // Ferry du Bosphore (Vapur)
        if ((idx + (side > 0 ? 2 : 0)) % 5 == 0 && quality != Regatta3DQuality.eco) {
          _addBosphorusFerry(items, x + 5.0, side * (_shoreZ - 2.3));
        }
      }
    }

    // Monuments d'Istanbul tous les ~155 m dès 55 m
    final firstMon = ((camPos.x - 40) / 155).floor() * 155 + 55;
    for (double mx = firstMon.toDouble(); mx <= camPos.x + 260; mx += 155) {
      if (mx < 40 || mx < camPos.x - 30) continue;
      final slot = ((mx - 55) / 155).round().abs() % 3;
      if (slot == 0) {
        final z = -(_shoreZ + 16.0);
        _landmark(items, () => _addHagiaSophia(items, mx, z, -1.0),
            (c, d) => _hagiaSophiaUltra(c, mx, z, -1.0, d));
      } else if (slot == 1) {
        final z = _shoreZ + 14.0;
        _landmark(items, () => _addGalataTower(items, mx, z, 1.0), (c, d) => _galataUltra(c, mx, z, 1.0, d));
      } else {
        final z = -(_shoreZ - 2.2);
        _landmark(items, () => _addMaidensTower(items, mx, z, -1.0), (c, d) => _maidensTowerUltra(c, mx, z, d));
      }
    }

    // Ponts d'Istanbul tous les 250 m (Pont du Bosphore & Pont de Galata)
    final firstBridge = ((camPos.x - 20) / 250).ceil() * 250;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 250; bx += 250) {
      if (bx <= 40) continue;
      final bIdx = (bx / 250).round().abs();
      if (bIdx.isOdd) {
        _landmark(items, () => _addBosphorusBridge(items, bx),
            (c, d) => _bosphorusUltra(c, bx, _shoreZ + 2.5, d));
      } else {
        _landmark(items, () => _addGalataBridge(items, bx),
            (c, d) => _galataBridgeUltra(c, bx, _shoreZ + 2.0, d));
      }
    }

    _collectBirds(items);
  }

  void _addCypressTree(List<RenderItem3D> items, double x, double z, double h) {
    final base = project(Vec3(x, 1.35, z));
    final top = project(Vec3(x, 1.35 + h, z));
    if (base == null || top == null) return;
    final pxH = (base.pt.dy - top.pt.dy).abs();
    if (pxH < 4) return;
    items.add(RenderItem3D(base.depth, (canvas) {
      final w = (pxH * 0.22).clamp(2.2, 9.0);
      final tree = Path()
        ..moveTo(top.pt.dx, top.pt.dy)
        ..quadraticBezierTo(base.pt.dx - w, (base.pt.dy + top.pt.dy) * 0.55, base.pt.dx - w * 0.4, base.pt.dy)
        ..lineTo(base.pt.dx + w * 0.4, base.pt.dy)
        ..quadraticBezierTo(base.pt.dx + w, (base.pt.dy + top.pt.dy) * 0.55, top.pt.dx, top.pt.dy)
        ..close();
      canvas.drawPath(tree, Paint()..color = theme.shade(theme.treeDark));
      if (_ultra && pxH > 12) {
        final lit = Path()
          ..moveTo(top.pt.dx, top.pt.dy)
          ..quadraticBezierTo(base.pt.dx + _sunSide * w, (base.pt.dy + top.pt.dy) * 0.55, base.pt.dx + _sunSide * w * 0.4, base.pt.dy)
          ..quadraticBezierTo(base.pt.dx + _sunSide * w * 0.2, (base.pt.dy + top.pt.dy) * 0.5, top.pt.dx, top.pt.dy)
          ..close();
        canvas.drawPath(lit, Paint()..color = theme.shade(theme.treeLight));
      }
    }));
  }

  void _addBosphorusFerry(List<RenderItem3D> items, double x, double z) {
    final p = project(Vec3(x + 5.5, 1.2, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      _drawBox3D(
        canvas,
        x0: x,
        x1: x + 12.0,
        y0: 0.0,
        y1: 1.5,
        zFront: z - 1.3,
        zBack: z + 1.3,
        side: 1.0,
        frontColor: const Color(0xFF1F2730),
        sideColor: const Color(0xFF121820),
        topColor: const Color(0xFFFDFDFD),
      );
      _drawBox3D(
        canvas,
        x0: x + 1.8,
        x1: x + 10.2,
        y0: 1.5,
        y1: 3.4,
        zFront: z - 1.0,
        zBack: z + 1.0,
        side: 1.0,
        frontColor: const Color(0xFFF8F9FA),
        sideColor: const Color(0xFFDDE2E6),
        topColor: const Color(0xFFE53935),
      );
      // Cheminée jaune et noire emblématique des vapur
      _drawBox3D(
        canvas,
        x0: x + 5.2,
        x1: x + 6.4,
        y0: 3.4,
        y1: 4.9,
        zFront: z - 0.5,
        zBack: z + 0.5,
        side: 1.0,
        frontColor: const Color(0xFFFBC02D),
        sideColor: const Color(0xFFF9A825),
        topColor: const Color(0xFF212121),
      );
    }));
  }

  void _addHagiaSophia(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 18, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      const roseStone = Color(0xFFD9B29C);
      const roseSide = Color(0xFFB38B76);
      const leadDome = Color(0xFF7B8794);

      _drawBox3D(
        canvas,
        x0: x - 15,
        x1: x + 15,
        y0: 0,
        y1: 16,
        zFront: z,
        zBack: z + side * 16,
        side: side,
        frontColor: roseStone,
        sideColor: roseSide,
        topColor: leadDome,
        strokeColor: Colors.black.withOpacity(0.18),
      );

      // Grand dôme central et demi-dômes
      final domeP = project(Vec3(x, 16, z + side * 6));
      if (domeP != null) {
        final dw = (domeP.scale * 18.0).clamp(20.0, 88.0);
        final dh = (domeP.scale * 14.0).clamp(15.0, 68.0);
        canvas.drawArc(
          Rect.fromCenter(center: domeP.pt, width: dw, height: dh),
          math.pi,
          math.pi,
          true,
          Paint()..color = theme.shade(leadDome),
        );
      }

      // 4 minarets élancés avec pointes coniques et lumières nocturnes
      for (final dx in [-15.5, -12.5, 12.5, 15.5]) {
        final mz = dx.abs() > 14 ? z : z + side * 12;
        final mb = project(Vec3(x + dx, 0, mz));
        final mt = project(Vec3(x + dx, 40, mz));
        if (mb != null && mt != null) {
          canvas.drawLine(
            mb.pt,
            mt.pt,
            Paint()
              ..color = theme.shade(const Color(0xFFEAD9C9))
              ..strokeWidth = (mb.scale * 1.0).clamp(2.2, 7.5),
          );
          if (theme.lightsOn) {
            canvas.drawCircle(
              Offset.lerp(mb.pt, mt.pt, 0.72)!,
              (mt.scale * 0.35).clamp(1.6, 4.5),
              Paint()..color = const Color(0xFFFFD57A),
            );
          }
        }
      }
    }));
  }

  void _addGalataTower(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 22, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      _drawBox3D(
        canvas,
        x0: x - 4.2,
        x1: x + 4.2,
        y0: 0,
        y1: 34,
        zFront: z,
        zBack: z + side * 8.4,
        side: side,
        frontColor: const Color(0xFFB5AA98),
        sideColor: const Color(0xFF8C8272),
        topColor: const Color(0xFF4F5A65),
        strokeColor: Colors.black.withOpacity(0.18),
      );
      // Galerie panoramique éclairée
      _drawBox3D(
        canvas,
        x0: x - 4.6,
        x1: x + 4.6,
        y0: 34,
        y1: 37.5,
        zFront: z - side * 0.3,
        zBack: z + side * 8.7,
        side: side,
        frontColor: theme.lightsOn ? const Color(0xFFFFD57A) : const Color(0xFFD6CCB9),
        sideColor: const Color(0xFFA89E8E),
        topColor: const Color(0xFF3E4A56),
      );
      // Toit conique en plomb
      final pL = project(Vec3(x - 4.8, 37.5, z));
      final pR = project(Vec3(x + 4.8, 37.5, z));
      final pTop = project(Vec3(x, 49.0, z + side * 4.2));
      if (pL != null && pR != null && pTop != null) {
        final cone = Path()
          ..moveTo(pL.pt.dx, pL.pt.dy)
          ..lineTo(pR.pt.dx, pR.pt.dy)
          ..lineTo(pTop.pt.dx, pTop.pt.dy)
          ..close();
        canvas.drawPath(cone, Paint()..color = theme.shade(const Color(0xFF3A4652)));
      }
    }));
  }

  void _addMaidensTower(List<RenderItem3D> items, double x, double z, double side) {
    final center = project(Vec3(x, 10, z));
    if (center == null) return;
    items.add(RenderItem3D(center.depth, (canvas) {
      // Îlot rocheux sur l'eau
      _drawBox3D(
        canvas,
        x0: x - 5.5,
        x1: x + 5.5,
        y0: -0.2,
        y1: 1.5,
        zFront: z - 3.0,
        zBack: z + 3.0,
        side: 1.0,
        frontColor: const Color(0xFF8D8579),
        sideColor: const Color(0xFF6B645A),
        topColor: const Color(0xFFC8BFB0),
      );
      // Bâtisse blanche & tour centrale (Kız Kulesi)
      _drawBox3D(
        canvas,
        x0: x - 3.5,
        x1: x + 3.5,
        y0: 1.5,
        y1: 7.5,
        zFront: z - 2.0,
        zBack: z + 2.0,
        side: 1.0,
        frontColor: const Color(0xFFF3EFE6),
        sideColor: const Color(0xFFD4CEC2),
        topColor: const Color(0xFFB55644),
      );
      _drawBox3D(
        canvas,
        x0: x - 1.5,
        x1: x + 1.5,
        y0: 7.5,
        y1: 16.5,
        zFront: z - 1.5,
        zBack: z + 1.5,
        side: 1.0,
        frontColor: const Color(0xFFFDFBF7),
        sideColor: const Color(0xFFDAD4C8),
        topColor: const Color(0xFF3E4A56),
      );
      final pTop = project(Vec3(x, 19.5, z));
      if (pTop != null && theme.lightsOn) {
        canvas.drawCircle(
          pTop.pt,
          (pTop.scale * 0.5).clamp(2.2, 6.0),
          Paint()..color = const Color(0xFFFFD57A),
        );
      }
    }));
  }

  void _addBosphorusBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.5;
    final pL = project(Vec3(x, 9.0, -halfW));
    final pR = project(Vec3(x, 9.0, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final pylonCol = theme.shade(const Color(0xFFE0E5EC));
      // Illumination LED emblématique du pont du Bosphore la nuit
      final ledColor = theme.lightsOn
          ? Color.lerp(
              const Color(0xFF40C4FF),
              const Color(0xFFE040FB),
              0.5 + 0.5 * math.sin(elapsed * 0.9),
            )!
          : theme.shade(const Color(0xFFCFD8DC));

      _drawQuad3D(
        canvas,
        Vec3(x - 1.8, 8.6, -halfW),
        Vec3(x - 1.8, 8.6, halfW),
        Vec3(x - 1.8, 9.8, halfW),
        Vec3(x - 1.8, 9.8, -halfW),
        ledColor,
      );

      // Deux grands pylônes en H sur les rives
      final pylonZ = _shoreZ + 1.0;
      for (final pz in [-pylonZ, pylonZ]) {
        _drawBox3D(
          canvas,
          x0: x - 1.2,
          x1: x + 1.2,
          y0: 0,
          y1: 36.0,
          zFront: pz - 1.4,
          zBack: pz + 1.4,
          side: 1.0,
          frontColor: pylonCol,
          sideColor: const Color(0xFFB0BEC5),
          topColor: pylonCol,
        );
      }

      // Câble porteur principal et suspentes obliques
      final pTopL = project(Vec3(x, 35.5, -pylonZ));
      final pTopR = project(Vec3(x, 35.5, pylonZ));
      final pMid = project(Vec3(x, 12.5, 0));
      if (pTopL != null && pTopR != null && pMid != null) {
        final cable = Path()
          ..moveTo(pTopL.pt.dx, pTopL.pt.dy)
          ..quadraticBezierTo(pMid.pt.dx, pMid.pt.dy, pTopR.pt.dx, pTopR.pt.dy);
        canvas.drawPath(
          cable,
          Paint()
            ..color = ledColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = (pMid.scale * 0.25).clamp(1.5, 3.2),
        );
      }
    }));
  }

  void _addGalataBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.0;
    final pL = project(Vec3(x, 4.8, -halfW));
    final pR = project(Vec3(x, 4.8, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;

    items.add(RenderItem3D(depth, (canvas) {
      final steel = theme.shade(const Color(0xFF4B5D6B));
      _drawQuad3D(
        canvas,
        Vec3(x - 1.6, 4.0, -halfW),
        Vec3(x - 1.6, 4.0, halfW),
        Vec3(x - 1.6, 5.4, halfW),
        Vec3(x - 1.6, 5.4, -halfW),
        steel,
      );
      if (theme.lightsOn) {
        for (int i = 0; i <= 5; i++) {
          final lz = -halfW + (i / 5.0) * (2 * halfW);
          final pl = project(Vec3(x, 6.2, lz));
          if (pl != null) {
            canvas.drawCircle(
              pl.pt,
              (pl.scale * 0.35).clamp(1.6, 4.5),
              Paint()..color = const Color(0xFFFFD57A),
            );
          }
        }
      }
    }));
  }

  // ===========================================================================
  // 8. BUDAPEST — LE DANUBE (Parlement hongrois, Pest, collines de Buda, Pont des Chaînes)
  // ===========================================================================

  void _drawBudapestHorizon(Canvas canvas, Size size, double horizonY) {
    // Collines de Buda en arrière-plan
    final hills = Path()..moveTo(0, horizonY + 1);
    for (int i = 0; i <= 14; i++) {
      final px = (i / 14.0) * size.width;
      final h = 14.0 + 18.0 * math.sin(i * 0.7 + 0.5).abs() + (i % 3) * 5.0;
      hills.lineTo(px, horizonY - h);
    }
    hills.lineTo(size.width, horizonY + 1);
    hills.close();
    _fillPaint.color = theme.mountainColor.withOpacity(0.55);
    canvas.drawPath(hills, _fillPaint);

    // Silhouette du Parlement hongrois à l'horizon
    final cx = size.width * 0.52;
    final sil = Path()
      ..moveTo(cx - 86, horizonY + 1)
      ..lineTo(cx - 86, horizonY - 18)
      ..lineTo(cx - 60, horizonY - 18)
      ..lineTo(cx - 56, horizonY - 30)
      ..lineTo(cx - 52, horizonY - 18)
      ..lineTo(cx - 18, horizonY - 18)
      ..lineTo(cx - 14, horizonY - 34)
      ..quadraticBezierTo(cx, horizonY - 52, cx + 14, horizonY - 34)
      ..lineTo(cx + 18, horizonY - 18)
      ..lineTo(cx + 52, horizonY - 18)
      ..lineTo(cx + 56, horizonY - 30)
      ..lineTo(cx + 60, horizonY - 18)
      ..lineTo(cx + 86, horizonY - 18)
      ..lineTo(cx + 86, horizonY + 1)
      ..close();
    _fillPaint.color =
        Color.lerp(theme.mountainColor, const Color(0xFF4A3528), 0.35)!
            .withOpacity(0.85);
    canvas.drawPath(sil, _fillPaint);
  }

  void _collectBudapestScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 32.0 : 22.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 235;

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFFBDA98C),
          capColor: const Color(0xFFD9C9B0),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFCE6B),
        );

        final zBld = side * (_shoreZ + 5.0);
        final h = 14.0 + ((idx.abs() * 11 + (side > 0 ? 5 : 2)) % 8);
        final facadePalette = [
          const Color(0xFFEBD9B9),
          const Color(0xFFE3C499),
          const Color(0xFFD8B89C),
          const Color(0xFFF0E4CE),
        ];
        final roofPalette = [
          const Color(0xFF8C3B2B),
          const Color(0xFF3E5C54),
          const Color(0xFF6B4232),
        ];
        _addBuilding3D(
          items,
          x: x + 0.8,
          zFront: zBld,
          side: side,
          lengthX: step - 1.6,
          depthZ: 10.5,
          heightY: h,
          frontColor: facadePalette[(idx.abs() + (side > 0 ? 1 : 0)) % 4],
          sideColor: const Color(0xFFB59A7B),
          roofColor: roofPalette[idx.abs() % 3],
          seed: idx * 37 + (side > 0 ? 7 : 3),
          mansardRoof: true,
          archedWindows: true,
          hasBalconies: idx % 2 == 0,
        );

        if (idx % 3 == 0 && quality != Regatta3DQuality.eco) {
          _addRoundTree(items, x + step * 0.5, side * (_shoreZ + 2.2), 6.0);
        }

        if ((idx + (side > 0 ? 2 : 0)) % 5 == 0 &&
            quality != Regatta3DQuality.eco) {
          _addBudapestBoat(items, x + 5, side * (_shoreZ - 1.8));
        }

        if (quality != Regatta3DQuality.eco && idx % 2 == 0) {
          _addWavingFlag(
            items,
            x: x + step * 0.25,
            y: 1.5,
            z: side * (_shoreZ + 0.9),
            color: idx % 4 == 0
                ? const Color(0xFFCD2A3E)
                : const Color(0xFF436F4D),
          );
        }
      }
    }

    // Monuments emblématiques de Budapest le long du Danube
    final firstCycle = math.max(80.0, ((camPos.x - 40) / 170.0).floor() * 170.0);
    for (double mx = firstCycle; mx <= camPos.x + 250; mx += 170.0) {
      final cycleIdx = (mx / 170.0).round();
      if (cycleIdx % 2 == 0) {
        final z = -(_shoreZ + 12.0);
        _landmark(items, () => _addBudapestParliament(items, mx, z), (c, d) => _parliamentUltra(c, mx, z, d),
            replace: true);
      } else {
        _landmark(items, () => _addChainBridge(items, mx + 35),
            (c, d) => _chainBridgeUltra(c, mx + 35, _shoreZ + 2.5, d));
      }
    }

    _collectBirds(items);
  }

  void _addBudapestParliament(List<RenderItem3D> items, double x, double z) {
    final p = project(Vec3(x, 10, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      final stone = theme.shade(const Color(0xFFF0E4CE));
      final stoneSide = theme.shade(const Color(0xFFCBBBA0));
      final roof = theme.shade(const Color(0xFF7D2E28));
      final gold = theme.shade(const Color(0xFFFFD166));
      // Aile principale néo-gothique
      _drawBox3D(
        canvas,
        x0: x - 20,
        x1: x + 20,
        y0: 0,
        y1: 16,
        zFront: z - 4,
        zBack: z + 4,
        side: -1.0,
        frontColor: stone,
        sideColor: stoneSide,
        topColor: roof,
      );
      // Dôme central + flèche dorée
      _drawBox3D(
        canvas,
        x0: x - 5.5,
        x1: x + 5.5,
        y0: 16,
        y1: 31,
        zFront: z - 3.5,
        zBack: z + 3.5,
        side: -1.0,
        frontColor: roof,
        sideColor: stoneSide,
        topColor: gold,
      );
      // Deux tourelles latérales
      for (final tx in [x - 14.0, x + 14.0]) {
        _drawBox3D(
          canvas,
          x0: tx - 2.2,
          x1: tx + 2.2,
          y0: 16,
          y1: 25,
          zFront: z - 2.0,
          zBack: z + 2.0,
          side: -1.0,
          frontColor: stone,
          sideColor: stoneSide,
          topColor: roof,
        );
      }
    }));
  }

  void _addChainBridge(List<RenderItem3D> items, double x) {
    final halfW = _shoreZ + 2.5;
    final pL = project(Vec3(x, 6.0, -halfW));
    final pR = project(Vec3(x, 6.0, halfW));
    if (pL == null || pR == null) return;
    final depth = (pL.depth + pR.depth) * 0.5;
    items.add(RenderItem3D(depth, (canvas) {
      final stone = theme.shade(const Color(0xFFD6C7AE));
      final stoneDark = theme.shade(const Color(0xFFA6967D));
      final iron = theme.shade(const Color(0xFF3E4A59));
      // Tablier du pont
      _drawQuad3D(
        canvas,
        Vec3(x - 1.8, 5.2, -halfW),
        Vec3(x - 1.8, 5.2, halfW),
        Vec3(x - 1.8, 6.5, halfW),
        Vec3(x - 1.8, 6.5, -halfW),
        iron,
      );
      // Deux grands pylônes en pierre style arc de triomphe
      final pylonZ = _shoreZ * 0.58;
      for (final pz in [-pylonZ, pylonZ]) {
        _drawBox3D(
          canvas,
          x0: x - 1.6,
          x1: x + 1.6,
          y0: 0,
          y1: 20.5,
          zFront: pz - 1.4,
          zBack: pz + 1.4,
          side: 1.0,
          frontColor: stone,
          sideColor: stoneDark,
          topColor: stone,
        );
      }
      // Chaînes caténaires
      final pTopL = project(Vec3(x, 19.5, -pylonZ));
      final pTopR = project(Vec3(x, 19.5, pylonZ));
      final pMid = project(Vec3(x, 7.2, 0));
      if (pTopL != null && pTopR != null && pMid != null) {
        final chain = Path()
          ..moveTo(pTopL.pt.dx, pTopL.pt.dy)
          ..quadraticBezierTo(pMid.pt.dx, pMid.pt.dy, pTopR.pt.dx, pTopR.pt.dy);
        _strokePaint
          ..color = theme.applyFog(const Color(0xFF2B3542), depth)
          ..strokeWidth = (pMid.scale * 0.22).clamp(1.4, 3.2);
        canvas.drawPath(chain, _strokePaint);
      }
      if (theme.lightsOn) {
        for (int i = 0; i <= 6; i++) {
          final lz = -halfW + (i / 6.0) * (2 * halfW);
          final pl = project(Vec3(x, 7.1, lz));
          if (pl != null) {
            _fillPaint.color = const Color(0xFFFFD166);
            canvas.drawCircle(
                pl.pt, (pl.scale * 0.34).clamp(1.5, 4.2), _fillPaint);
          }
        }
      }
    }));
  }

  void _addBudapestBoat(List<RenderItem3D> items, double x, double z) {
    final bob = math.sin(elapsed * 1.9 + x * 0.15) * 0.09;
    final p = project(Vec3(x, 0.5 + bob, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      final hull = theme.shade(const Color(0xFFF5F5F5));
      final trim = theme.shade(const Color(0xFF1D4E89));
      _drawBox3D(
        canvas,
        x0: x - 6.0,
        x1: x + 6.0,
        y0: 0.1 + bob,
        y1: 1.5 + bob,
        zFront: z - 1.3,
        zBack: z + 1.3,
        side: z > 0 ? 1.0 : -1.0,
        frontColor: hull,
        sideColor: trim,
        topColor: const Color(0xFFD4A373),
      );
      _drawBox3D(
        canvas,
        x0: x - 3.5,
        x1: x + 3.5,
        y0: 1.5 + bob,
        y1: 2.8 + bob,
        zFront: z - 0.9,
        zBack: z + 0.9,
        side: z > 0 ? 1.0 : -1.0,
        frontColor: const Color(0xFFE0F2FE),
        sideColor: trim,
        topColor: hull,
      );
    }));
  }

  // ===========================================================================
  // 9. PHNOM PENH — LE MÉKONG (Palmiers, Pagodes dorées, Quais & Pirogues bois)
  // ===========================================================================

  void _drawPhnomPenhHorizon(Canvas canvas, Size size, double horizonY) {
    // Brume tropicale + palmeraie lointaine + silhouettes de toits khmers dorés
    final canopy = Path()..moveTo(0, horizonY + 1);
    for (int i = 0; i <= 18; i++) {
      final px = (i / 18.0) * size.width;
      final h = 10.0 + ((i * 19) % 14);
      canopy.lineTo(px, horizonY - h);
    }
    canopy.lineTo(size.width, horizonY + 1);
    canopy.close();
    _fillPaint.color =
        Color.lerp(theme.treeDark, theme.fogColor, 0.58)!.withOpacity(0.78);
    canvas.drawPath(canopy, _fillPaint);

    // Flèches dorées de pagodes à l'horizon
    final goldSil = Color.lerp(const Color(0xFFE0A82E), theme.fogColor, 0.45)!;
    for (final rx in [0.24, 0.62, 0.80]) {
      final px = size.width * rx;
      final spire = Path()
        ..moveTo(px - 18, horizonY)
        ..lineTo(px - 10, horizonY - 14)
        ..lineTo(px, horizonY - 34)
        ..lineTo(px + 10, horizonY - 14)
        ..lineTo(px + 18, horizonY)
        ..close();
      _fillPaint.color = goldSil.withOpacity(0.85);
      canvas.drawPath(spire, _fillPaint);
    }
  }

  void _collectPhnomPenhScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 30.0 : 20.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 230;

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFFB39C7D),
          capColor: const Color(0xFFD9C39E),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFC145),
        );

        // Végétation tropicale dense : palmiers + arbres tropicaux
        final palmH = 9.0 + (idx.abs() % 4) * 1.4;
        _addPalmTree(
          items,
          x + step * 0.25,
          side * (_shoreZ + 2.4),
          palmH,
          side,
        );
        if (quality != Regatta3DQuality.eco) {
          _addRoundTree(
            items,
            x + step * 0.72,
            side * (_shoreZ + 4.5),
            6.8 + (idx.abs() % 3),
          );
        }

        // Bâtiments coloniaux & échoppes colorées le long du quai Sisowath
        if (idx % 2 == 0) {
          final zBld = side * (_shoreZ + 7.5);
          final facades = [
            const Color(0xFFF5DFA6),
            const Color(0xFFF2C6A0),
            const Color(0xFFFAF0DC),
          ];
          _addBuilding3D(
            items,
            x: x + 1.0,
            zFront: zBld,
            side: side,
            lengthX: step - 2.0,
            depthZ: 9.0,
            heightY: 11.0 + (idx.abs() % 5),
            frontColor: facades[idx.abs() % 3],
            sideColor: const Color(0xFFC2A882),
            roofColor: const Color(0xFFB84A27),
            seed: idx * 41 + (side > 0 ? 9 : 2),
            mansardRoof: true,
          );
        }

        // Embarcations traditionnelles en bois amarrées sur le Mékong
        if ((idx + (side > 0 ? 1 : 0)) % 4 == 0 &&
            quality != Regatta3DQuality.eco) {
          _addMekongWoodenBoat(items, x + 6, side * (_shoreZ - 1.7));
        }

        if (quality != Regatta3DQuality.eco && idx % 3 == 0) {
          _addWavingFlag(
            items,
            x: x + step * 0.5,
            y: 1.5,
            z: side * (_shoreZ + 0.9),
            color: idx.isEven
                ? const Color(0xFFE63946)
                : const Color(0xFFFFB703),
          );
        }
      }
    }

    // Pagodes à toits dorés réparties sur les rives
    final firstPagoda = math.max(70.0, ((camPos.x - 40) / 140.0).floor() * 140.0);
    for (double px = firstPagoda; px <= camPos.x + 240; px += 140.0) {
      final pIdx = (px / 140.0).round();
      final side = pIdx.isEven ? -1.0 : 1.0;
      final z = side * (_shoreZ + 11.0);
      _landmark(items, () => _addMekongPagoda(items, px, z, side), (c, d) => _pagodaUltra(c, px, z, d),
          replace: true);
    }

    _collectBirds(items);
  }

  void _addMekongPagoda(
      List<RenderItem3D> items, double x, double z, double side) {
    final p = project(Vec3(x, 8, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      final wall = theme.shade(const Color(0xFFFAF3E3));
      final wallSide = theme.shade(const Color(0xFFD6C9B0));
      final gold = theme.shade(const Color(0xFFFFC300));
      final redRoof = theme.shade(const Color(0xFFB71C1C));
      _drawBox3D(
        canvas,
        x0: x - 8.5,
        x1: x + 8.5,
        y0: 0,
        y1: 10,
        zFront: z - 4.5,
        zBack: z + 4.5,
        side: side,
        frontColor: wall,
        sideColor: wallSide,
        topColor: redRoof,
      );
      // Double toiture dorée étagée
      _drawBox3D(
        canvas,
        x0: x - 6.0,
        x1: x + 6.0,
        y0: 10,
        y1: 15,
        zFront: z - 3.0,
        zBack: z + 3.0,
        side: side,
        frontColor: gold,
        sideColor: redRoof,
        topColor: gold,
      );
      // Flèche pointue dorée
      final pBaseL = project(Vec3(x - 2.0, 15, z));
      final pBaseR = project(Vec3(x + 2.0, 15, z));
      final pTip = project(Vec3(x, 24, z));
      if (pBaseL != null && pBaseR != null && pTip != null) {
        final spire = Path()
          ..moveTo(pBaseL.pt.dx, pBaseL.pt.dy)
          ..lineTo(pTip.pt.dx, pTip.pt.dy)
          ..lineTo(pBaseR.pt.dx, pBaseR.pt.dy)
          ..close();
        _fillPaint.color = theme.applyFog(gold, p.depth);
        canvas.drawPath(spire, _fillPaint);
      }
    }));
  }

  void _addMekongWoodenBoat(List<RenderItem3D> items, double x, double z) {
    final bob = math.sin(elapsed * 2.1 + x * 0.2) * 0.08;
    final p = project(Vec3(x, 0.4 + bob, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      final wood = theme.shade(const Color(0xFF7A4B2A));
      final woodDark = theme.shade(const Color(0xFF4F2E18));
      final canopy = theme.shade(const Color(0xFF2B6CB0));
      _drawBox3D(
        canvas,
        x0: x - 5.2,
        x1: x + 5.2,
        y0: 0.05 + bob,
        y1: 0.9 + bob,
        zFront: z - 0.85,
        zBack: z + 0.85,
        side: z > 0 ? 1.0 : -1.0,
        frontColor: wood,
        sideColor: woodDark,
        topColor: wood,
      );
      // Petit toit en bambou/toile
      _drawBox3D(
        canvas,
        x0: x - 1.8,
        x1: x + 1.8,
        y0: 0.9 + bob,
        y1: 2.0 + bob,
        zFront: z - 0.75,
        zBack: z + 0.75,
        side: z > 0 ? 1.0 : -1.0,
        frontColor: canopy,
        sideColor: woodDark,
        topColor: canopy,
      );
    }));
  }

  // ===========================================================================
  // 10. SPECTATEURS, TRIBUNES D'ARRIVÉE & DRAPEAUX ANIMÉS
  // ===========================================================================

  void _addWavingFlag(
    List<RenderItem3D> items, {
    required double x,
    required double y,
    required double z,
    required Color color,
  }) {
    final pBase = project(Vec3(x, y, z));
    final pTop = project(Vec3(x, y + 4.2, z));
    if (pBase == null || pTop == null) return;
    items.add(RenderItem3D(pBase.depth, (canvas) {
      _strokePaint
        ..color = theme.applyFog(const Color(0xFFD1D5DB), pBase.depth)
        ..strokeWidth = (pBase.scale * 0.14).clamp(1.0, 3.0);
      canvas.drawLine(pBase.pt, pTop.pt, _strokePaint);

      final wave = math.sin(elapsed * 4.5 + x * 0.4) * (pTop.scale * 0.22);
      final fw = (pTop.scale * 1.15).clamp(4.0, 18.0);
      final fh = (pTop.scale * 0.65).clamp(2.5, 10.0);
      final flag = Path()
        ..moveTo(pTop.pt.dx, pTop.pt.dy)
        ..lineTo(pTop.pt.dx + fw, pTop.pt.dy + fh * 0.25 + wave)
        ..lineTo(pTop.pt.dx + fw * 0.85, pTop.pt.dy + fh + wave * 0.6)
        ..lineTo(pTop.pt.dx, pTop.pt.dy + fh)
        ..close();
      _fillPaint.color = theme.applyFog(color, pTop.depth);
      canvas.drawPath(flag, _fillPaint);
    }));
  }

  // ===========================================================================
  // 10. DELFT (PAYS-BAS) — CANAUX, QUAIS EN BRIQUES, MAISONS À PIGNONS,
  //     MOULINS À VENT, NIEUWE KERK & OUDE KERK
  // ===========================================================================

  /// Sol continu derrière les quais en briques de Delft (pavés + polder vert)
  /// garantissant qu'aucune eau ne déborde sur les quais ni derrière les maisons.
  void _drawDelftGroundAndPolders(Canvas canvas, Size size, double horizonY) {
    const quayY = 1.35;
    final polderBase = theme.shade(const Color(0xFF477843), 0.94);
    final polderFar = theme.applyFog(polderBase, 220.0);
    final cobbleBase = theme.shade(const Color(0xFFA89282), 0.96);
    final cobbleFar = theme.applyFog(cobbleBase, 210.0);

    const sampleDistances = <double>[
      420, 320, 240, 180, 140, 105, 80, 60, 44, 32, 22, 14, 8, 4, 1.8, 0.8
    ];

    for (final side in const [-1.0, 1.0]) {
      final outerEdgeX = side < 0 ? -4.0 : size.width + 4.0;
      final quayEdgePts = <Offset>[];
      final streetBackPts = <Offset>[];

      for (final d in sampleDistances) {
        final wx = camPos.x + d;
        final pEdge = project(Vec3(wx, quayY, side * _shoreZ));
        final pBack = project(Vec3(wx, quayY, side * (_shoreZ + 12.5)));
        if (pEdge != null) quayEdgePts.add(pEdge.pt);
        if (pBack != null) streetBackPts.add(pBack.pt);
      }
      if (quayEdgePts.length < 2) continue;

      // 1. Polder vert continu derrière les rangées de maisons
      final polderPath = Path()..moveTo(outerEdgeX, horizonY - 0.5);
      for (final pt in quayEdgePts) {
        polderPath.lineTo(pt.dx, math.max(horizonY - 0.5, pt.dy));
      }
      polderPath
        ..lineTo(quayEdgePts.last.dx, size.height + 2)
        ..lineTo(outerEdgeX, size.height + 2)
        ..close();

      final groundRect = Rect.fromLTWH(0, horizonY, size.width, size.height - horizonY);
      _fillPaint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [polderFar, polderBase],
      ).createShader(groundRect);
      canvas.drawPath(polderPath, _fillPaint);
      _fillPaint.shader = null;

      // 2. Bande continue de pavés de brique / pierre longeant le quai
      if (streetBackPts.length == quayEdgePts.length) {
        final cobblePath = Path()
          ..moveTo(quayEdgePts.first.dx, math.max(horizonY, quayEdgePts.first.dy));
        for (int i = 1; i < quayEdgePts.length; i++) {
          cobblePath.lineTo(quayEdgePts[i].dx, math.max(horizonY, quayEdgePts[i].dy));
        }
        for (int i = streetBackPts.length - 1; i >= 0; i--) {
          cobblePath.lineTo(streetBackPts[i].dx, math.max(horizonY, streetBackPts[i].dy));
        }
        cobblePath.close();

        _fillPaint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [cobbleFar, cobbleBase],
        ).createShader(groundRect);
        canvas.drawPath(cobblePath, _fillPaint);
        _fillPaint.shader = null;
      }
    }
  }

  void _drawDelftHorizon(Canvas canvas, Size size, double horizonY) {
    final silColor = theme.isNight
        ? const Color(0xFF141B2E)
        : theme.shade(const Color(0xFF5D4C4A), 0.88);
    final farColor = theme.isNight
        ? const Color(0xFF0E1424)
        : Color.lerp(silColor, theme.fogColor, 0.42)!;
    final parallax = (camPos.x * 0.03) % 240;

    // Ligne de toits hollandais à pignons
    final roofPath = Path()..moveTo(0, horizonY + 1);
    for (double x = -30; x <= size.width + 30; x += 22) {
      final idx = ((x + parallax) / 22).floor();
      final h = 9.0 + ((idx * 13).abs() % 11);
      roofPath
        ..lineTo(x, horizonY - h)
        ..lineTo(x + 9, horizonY - h - (idx.isEven ? 6 : 3))
        ..lineTo(x + 18, horizonY - h)
        ..lineTo(x + 22, horizonY - 4);
    }
    roofPath
      ..lineTo(size.width, horizonY + 1)
      ..close();
    _fillPaint.color = farColor.withOpacity(0.76);
    canvas.drawPath(roofPath, _fillPaint);

    // Nieuwe Kerk (flèche gothique haute et élancée à droite)
    final nkX = size.width * 0.68 - (camPos.x * 0.01 % 40);
    _fillPaint.color = silColor.withOpacity(0.86);
    canvas.drawRect(Rect.fromLTWH(nkX - 6, horizonY - 42, 12, 43), _fillPaint);
    canvas.drawRect(Rect.fromLTWH(nkX - 4.5, horizonY - 56, 9, 14), _fillPaint);
    final nkSpire = Path()
      ..moveTo(nkX - 4.5, horizonY - 56)
      ..lineTo(nkX, horizonY - 78)
      ..lineTo(nkX + 4.5, horizonY - 56)
      ..close();
    canvas.drawPath(nkSpire, _fillPaint);

    // Oude Kerk (clocher en briques massif légèrement incliné à gauche)
    final okX = size.width * 0.27 - (camPos.x * 0.01 % 36);
    final okTower = Path()
      ..moveTo(okX - 7, horizonY + 1)
      ..lineTo(okX - 4.5, horizonY - 48)
      ..lineTo(okX + 6.5, horizonY - 48)
      ..lineTo(okX + 5.5, horizonY + 1)
      ..close();
    canvas.drawPath(okTower, _fillPaint);
    final okSpire = Path()
      ..moveTo(okX - 4.5, horizonY - 48)
      ..lineTo(okX + 1.8, horizonY - 62)
      ..lineTo(okX + 6.5, horizonY - 48)
      ..close();
    canvas.drawPath(okSpire, _fillPaint);

    // Deux moulins à vent lointains à l'horizon
    for (final wf in const [0.14, 0.84]) {
      final wx = size.width * wf;
      final mill = Path()
        ..moveTo(wx - 7, horizonY + 1)
        ..lineTo(wx - 3.5, horizonY - 22)
        ..lineTo(wx + 3.5, horizonY - 22)
        ..lineTo(wx + 7, horizonY + 1)
        ..close();
      canvas.drawPath(mill, _fillPaint);
      final angle = quality == Regatta3DQuality.eco ? 0.6 : elapsed * 0.45 + wf * 4.0;
      final hub = Offset(wx, horizonY - 20);
      _strokePaint
        ..color = silColor.withOpacity(0.82)
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.butt;
      for (int i = 0; i < 4; i++) {
        final a = angle + i * math.pi * 0.5;
        canvas.drawLine(
          hub,
          Offset(hub.dx + math.cos(a) * 16, hub.dy + math.sin(a) * 16),
          _strokePaint,
        );
      }
    }
  }

  void _collectDelftScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco ? 28.0 : 20.0;
    final startX = ((camPos.x - 25) / step).floor() * step;
    final endX = camPos.x + 235;

    const brickPalette = [
      Color(0xFF9A4434), // Brique rouge hollandaise
      Color(0xFFB56B45), // Terre cuite chaude
      Color(0xFF7B3B31), // Brique sombre
      Color(0xFFC9A66B), // Ocre / pierre claire
      Color(0xFF5D6D5E), // Vert-gris sauge traditionnel
    ];
    const roofPalette = [
      Color(0xFF4B3732),
      Color(0xFF9A3E2A),
      Color(0xFF39424B),
    ];

    for (double x = startX; x <= endX; x += step) {
      final idx = (x / step).round();
      for (final side in [-1.0, 1.0]) {
        // Quai en briques néerlandaises bien délimité
        _addQuaySegment(
          items,
          x: x,
          lengthX: step + 0.5,
          side: side,
          stoneColor: const Color(0xFF8C4A3A),
          capColor: const Color(0xFFB8A394),
          withLamp: idx % 2 == 0,
          lampColor: const Color(0xFFFFCF70),
        );

        // Deux maisons hollandaises étroites à pignons par bloc de quai
        final housesPerStep = quality == Regatta3DQuality.eco ? 1 : 2;
        final houseW = (step - 1.4) / housesPerStep;
        for (int hIdx = 0; hIdx < housesPerStep; hIdx++) {
          final seed = idx * 17 + hIdx * 7 + (side > 0 ? 5 : 2);
          final hx = x + 0.7 + hIdx * houseW;
          final hHeight = 10.5 + (seed.abs() % 6) * 1.1;
          _addDutchGableHouse(
            items,
            x: hx,
            zFront: side * (_shoreZ + 5.0),
            side: side,
            lengthX: houseW - 0.35,
            depthZ: 9.0,
            heightY: hHeight,
            brickColor: brickPalette[seed.abs() % brickPalette.length],
            roofColor: roofPalette[seed.abs() % roofPalette.length],
            gableStyle: seed.abs() % 3, // 0: escalier, 1: cloche, 2: bec
            seed: seed,
          );
        }

        // Tilleuls alignés le long du canal
        if (idx % 2 != 0 && quality != Regatta3DQuality.eco) {
          _addRoundTree(items, x + step * 0.5, side * (_shoreZ + 2.2), 5.8);
        }

        // Petite barque en bois amarrée au quai
        if ((idx + (side > 0 ? 1 : 0)) % 5 == 0 && quality != Regatta3DQuality.eco) {
          _addDelftCanalBoat(items, x + 5.0, side * (_shoreZ - 1.65));
        }
      }
    }

    // Monuments emblématiques de Delft en alternance : Moulin, Nieuwe Kerk, Oude Kerk
    final firstMon = math.max(70.0, ((camPos.x - 40) / 150.0).floor() * 150.0);
    for (double mx = firstMon; mx <= camPos.x + 250; mx += 150.0) {
      final slot = (mx / 150.0).round().abs() % 3;
      if (slot == 0) {
        final z = -(_shoreZ + 17.5);
        _landmark(items, () => _addDutchWindmill(items, mx, z, -1.0), (c, d) => _windmillUltra(c, mx, z, -1.0, d));
      } else if (slot == 1) {
        final z = _shoreZ + 17.0;
        _landmark(items, () => _addDelftNieuweKerk(items, mx, z, 1.0),
            (c, d) => _nieuweKerkUltra(c, mx, z, 1.0, d));
      } else {
        final z = -(_shoreZ + 17.0);
        _landmark(items, () => _addDelftOudeKerk(items, mx, z, -1.0), (c, d) => _oudeKerkUltra(c, mx, z, -1.0, d));
      }
    }

    // Petits ponts en arc en briques traversant le canal
    final firstBridge = ((camPos.x - 20) / 220.0).ceil() * 220.0;
    for (double bx = firstBridge; bx <= camPos.x + 240; bx += 220.0) {
      if (bx <= 45) continue;
      _landmark(items, () => _addDelftCanalBridge(items, bx), (c, d) => _canalBridgeUltra(c, bx, d));
    }

    _collectBirds(items);
  }

  void _addDutchGableHouse(
    List<RenderItem3D> items, {
    required double x,
    required double zFront,
    required double side,
    required double lengthX,
    required double depthZ,
    required double heightY,
    required Color brickColor,
    required Color roofColor,
    required int gableStyle,
    required int seed,
  }) {
    final centerProj = project(Vec3(x + lengthX * 0.5, heightY * 0.45, zFront));
    if (centerProj == null) return;
    final zBack = zFront + side * depthZ;
    final sideBrick = Color.lerp(brickColor, Colors.black, 0.24)!;
    final gableTop = heightY + 3.0;
    final frontNormal = Vec3(0, 0, -side);

    items.add(RenderItem3D(centerProj.depth, (canvas) {
      // Corps en briques
      _drawBox3D(
        canvas,
        x0: x,
        x1: x + lengthX,
        y0: 0,
        y1: heightY,
        zFront: zFront,
        zBack: zBack,
        side: side,
        frontColor: brickColor,
        sideColor: sideBrick,
        topColor: roofColor,
        strokeColor: Colors.black.withOpacity(0.14),
      );

      // Pignon hollandais caractéristique (escalier, cloche ou bec)
      final pL = project(Vec3(x, heightY, zFront));
      final pR = project(Vec3(x + lengthX, heightY, zFront));
      final pMid = project(Vec3(x + lengthX * 0.5, gableTop, zFront));
      if (pL != null && pR != null && pMid != null) {
        final gableColor = theme.applyFog(_faceShade(brickColor, frontNormal), centerProj.depth);
        final trimColor = theme.applyFog(theme.shade(const Color(0xFFF3EFE6)), centerProj.depth);
        final gPath = Path()..moveTo(pL.pt.dx, pL.pt.dy);
        if (gableStyle == 0) {
          // Trapgevel (pignon à redans / escalier)
          final pS1 = project(Vec3(x + lengthX * 0.22, heightY + 1.1, zFront));
          final pS2 = project(Vec3(x + lengthX * 0.22, heightY + 2.0, zFront));
          final pS3 = project(Vec3(x + lengthX * 0.78, heightY + 2.0, zFront));
          final pS4 = project(Vec3(x + lengthX * 0.78, heightY + 1.1, zFront));
          if (pS1 != null && pS2 != null && pS3 != null && pS4 != null) {
            gPath
              ..lineTo(pS1.pt.dx, pS1.pt.dy)
              ..lineTo(pS2.pt.dx, pS2.pt.dy)
              ..lineTo(pMid.pt.dx, pMid.pt.dy)
              ..lineTo(pS3.pt.dx, pS3.pt.dy)
              ..lineTo(pS4.pt.dx, pS4.pt.dy)
              ..lineTo(pR.pt.dx, pR.pt.dy);
          } else {
            gPath..lineTo(pMid.pt.dx, pMid.pt.dy)..lineTo(pR.pt.dx, pR.pt.dy);
          }
        } else if (gableStyle == 1) {
          // Klokgevel (pignon en cloche)
          final pC1 = project(Vec3(x + lengthX * 0.25, heightY + 1.6, zFront));
          final pC2 = project(Vec3(x + lengthX * 0.75, heightY + 1.6, zFront));
          if (pC1 != null && pC2 != null) {
            gPath
              ..quadraticBezierTo(pC1.pt.dx, pC1.pt.dy, pMid.pt.dx, pMid.pt.dy)
              ..quadraticBezierTo(pC2.pt.dx, pC2.pt.dy, pR.pt.dx, pR.pt.dy);
          } else {
            gPath..lineTo(pMid.pt.dx, pMid.pt.dy)..lineTo(pR.pt.dx, pR.pt.dy);
          }
        } else {
          // Tuitgevel (pignon en bec / triangulaire élancé)
          gPath
            ..lineTo(pMid.pt.dx, pMid.pt.dy)
            ..lineTo(pR.pt.dx, pR.pt.dy);
        }
        gPath.close();
        _fillPaint.color = gableColor;
        canvas.drawPath(gPath, _fillPaint);
        _strokePaint
          ..color = trimColor
          ..strokeWidth = (centerProj.scale * 0.08).clamp(0.8, 2.2)
          ..strokeCap = StrokeCap.butt;
        canvas.drawPath(gPath, _strokePaint);
      }

      // Fenêtres hollandaises à cadres blancs (lumière chaude au crépuscule/nuit)
      if (centerProj.depth < 165 && quality != Regatta3DQuality.eco) {
        final cols = lengthX > 7.5 ? 3 : 2;
        final rows = heightY > 12.5 ? 3 : 2;
        final winLit = theme.lightsOn
            ? const Color(0xFFFFD580)
            : const Color(0xFF283847);
        final frameCol = theme.applyFog(
          theme.shade(const Color(0xFFF5F1E8), 1.05),
          centerProj.depth,
        );
        for (int r = 0; r < rows; r++) {
          final wy0 = 2.6 + r * 3.1;
          final wy1 = wy0 + 1.8;
          if (wy1 > heightY - 0.8) continue;
          for (int c = 0; c < cols; c++) {
            final wx0 = x + lengthX * (0.14 + c * (0.72 / cols));
            final wx1 = wx0 + (lengthX * 0.44 / cols);
            final isOn = theme.lightsOn && ((seed + r * 5 + c * 3) % 3 != 0);
            _drawQuad3D(
              canvas,
              Vec3(wx0, wy0, zFront - side * 0.05),
              Vec3(wx1, wy0, zFront - side * 0.05),
              Vec3(wx1, wy1, zFront - side * 0.05),
              Vec3(wx0, wy1, zFront - side * 0.05),
              isOn ? winLit : theme.shade(winLit),
              strokeColor: frameCol,
              strokeWidth: 0.9,
            );
          }
        }
      }
    }));
  }

  void _addDutchWindmill(List<RenderItem3D> items, double x, double z, double side) {
    final pBase = project(Vec3(x, 12.0, z));
    if (pBase == null) return;
    final facingZ = z - side * 2.8;
    const baseY = 1.35;

    items.add(RenderItem3D(pBase.depth, (canvas) {
      final brickBody = theme.shade(const Color(0xFF7D4B3B));
      final thatchCap = theme.shade(const Color(0xFF3E3129));
      final woodGallery = theme.shade(const Color(0xFFD9CFC1));

      // Tour octogonale conique en briques / bois
      _drawQuad3D(
        canvas,
        Vec3(x - 4.8, baseY, z),
        Vec3(x + 4.8, baseY, z),
        Vec3(x + 2.6, baseY + 19.5, z),
        Vec3(x - 2.6, baseY + 19.5, z),
        brickBody,
        strokeColor: Colors.black.withOpacity(0.18),
      );

      // Galerie / balcon blanc typique des moulins hollandais
      _drawBox3D(
        canvas,
        x0: x - 5.2,
        x1: x + 5.2,
        y0: baseY + 7.2,
        y1: baseY + 7.9,
        zFront: z - 2.5,
        zBack: z + 2.5,
        side: side,
        frontColor: woodGallery,
        sideColor: Color.lerp(woodGallery, Colors.black, 0.18)!,
        topColor: woodGallery,
      );

      // Coiffe arrondie
      _drawBox3D(
        canvas,
        x0: x - 2.9,
        x1: x + 2.9,
        y0: baseY + 19.2,
        y1: baseY + 23.0,
        zFront: z - 2.2,
        zBack: z + 2.2,
        side: side,
        frontColor: thatchCap,
        sideColor: Color.lerp(thatchCap, Colors.black, 0.2)!,
        topColor: Color.lerp(thatchCap, Colors.white, 0.08)!,
      );

      // 4 grandes pales en treillis animées lentement
      final hub = project(Vec3(x, baseY + 20.6, facingZ));
      if (hub != null) {
        final bladeLen = (hub.scale * 13.5).clamp(14.0, 92.0);
        final angle = quality == Regatta3DQuality.eco ? 0.55 : elapsed * 0.55 + x * 0.05;
        final sailCol = theme.applyFog(theme.shade(const Color(0xFFF3ECE1)), hub.depth);
        final sparCol = theme.applyFog(theme.shade(const Color(0xFF4E342E)), hub.depth);

        for (int i = 0; i < 4; i++) {
          final a = angle + i * math.pi * 0.5;
          final dx = math.cos(a);
          final dy = math.sin(a);
          final nx = -dy;
          final ny = dx;

          final tip = Offset(hub.pt.dx + dx * bladeLen, hub.pt.dy + dy * bladeLen);
          final sailStart = Offset(hub.pt.dx + dx * bladeLen * 0.22, hub.pt.dy + dy * bladeLen * 0.22);
          final sailW = (bladeLen * 0.16).clamp(2.5, 13.0);

          final sail = Path()
            ..moveTo(sailStart.dx, sailStart.dy)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(tip.dx + nx * sailW, tip.dy + ny * sailW)
            ..lineTo(sailStart.dx + nx * sailW, sailStart.dy + ny * sailW)
            ..close();
          _fillPaint.color = sailCol.withOpacity(0.86);
          canvas.drawPath(sail, _fillPaint);

          _strokePaint
            ..color = sparCol
            ..strokeWidth = (bladeLen * 0.045).clamp(1.2, 3.6)
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(hub.pt, tip, _strokePaint);
        }
        _fillPaint.color = sparCol;
        canvas.drawCircle(hub.pt, (bladeLen * 0.08).clamp(2.0, 6.0), _fillPaint);
      }
    }));
  }

  void _addDelftNieuweKerk(List<RenderItem3D> items, double x, double z, double side) {
    final pCenter = project(Vec3(x, 18.0, z));
    if (pCenter == null) return;
    const baseY = 1.35;

    items.add(RenderItem3D(pCenter.depth, (canvas) {
      const brick = Color(0xFF9C6047);
      const stone = Color(0xFFD5C4AB);
      const spireSlate = Color(0xFF3E4B57);

      // Nef gothique
      _drawBox3D(
        canvas,
        x0: x - 14.0,
        x1: x + 14.0,
        y0: baseY,
        y1: baseY + 13.5,
        zFront: z - side * 5.0,
        zBack: z + side * 5.0,
        side: side,
        frontColor: brick,
        sideColor: Color.lerp(brick, Colors.black, 0.22)!,
        topColor: spireSlate,
      );
      // Grande tour carrée en briques et pierre claire
      _drawBox3D(
        canvas,
        x0: x - 4.4,
        x1: x + 4.4,
        y0: baseY,
        y1: baseY + 28.0,
        zFront: z - side * 4.2,
        zBack: z + side * 4.2,
        side: side,
        frontColor: brick,
        sideColor: Color.lerp(brick, Colors.black, 0.22)!,
        topColor: stone,
      );
      // Niveau lanterne en pierre claire
      _drawBox3D(
        canvas,
        x0: x - 3.0,
        x1: x + 3.0,
        y0: baseY + 28.0,
        y1: baseY + 36.0,
        zFront: z - side * 2.8,
        zBack: z + side * 2.8,
        side: side,
        frontColor: stone,
        sideColor: Color.lerp(stone, Colors.black, 0.18)!,
        topColor: spireSlate,
      );
      // Flèche octogonale haute caractéristique
      final pL = project(Vec3(x - 2.9, baseY + 36.0, z));
      final pR = project(Vec3(x + 2.9, baseY + 36.0, z));
      final pTip = project(Vec3(x, baseY + 52.0, z));
      if (pL != null && pR != null && pTip != null) {
        final spire = Path()
          ..moveTo(pL.pt.dx, pL.pt.dy)
          ..lineTo(pTip.pt.dx, pTip.pt.dy)
          ..lineTo(pR.pt.dx, pR.pt.dy)
          ..close();
        _fillPaint.color = theme.applyFog(theme.shade(spireSlate), pCenter.depth);
        canvas.drawPath(spire, _fillPaint);
      }
    }));
  }

  void _addDelftOudeKerk(List<RenderItem3D> items, double x, double z, double side) {
    final pCenter = project(Vec3(x, 15.0, z));
    if (pCenter == null) return;
    const baseY = 1.35;

    items.add(RenderItem3D(pCenter.depth, (canvas) {
      const brick = Color(0xFF8C4C3B);
      const darkBrick = Color(0xFF6B372B);
      const roofSlate = Color(0xFF39424B);

      // Nef en briques
      _drawBox3D(
        canvas,
        x0: x - 12.0,
        x1: x + 12.0,
        y0: baseY,
        y1: baseY + 12.0,
        zFront: z - side * 4.5,
        zBack: z + side * 4.5,
        side: side,
        frontColor: brick,
        sideColor: darkBrick,
        topColor: roofSlate,
      );

      // Clocher carré massif légèrement penché ("Scheve Jan")
      const tiltX = 2.0;
      _drawQuad3D(
        canvas,
        Vec3(x - 4.2, baseY, z - side * 3.8),
        Vec3(x + 4.2, baseY, z - side * 3.8),
        Vec3(x + 3.8 + tiltX, baseY + 29.0, z - side * 3.8),
        Vec3(x - 3.8 + tiltX, baseY + 29.0, z - side * 3.8),
        _faceShade(brick, Vec3(0, 0, -side)),
        strokeColor: Colors.black.withOpacity(0.16),
      );

      // Flèche + tourelles d'angle
      final pL = project(Vec3(x - 3.4 + tiltX, baseY + 29.0, z - side * 3.8));
      final pR = project(Vec3(x + 3.4 + tiltX, baseY + 29.0, z - side * 3.8));
      final pTip = project(Vec3(x + tiltX + 0.5, baseY + 42.0, z - side * 3.8));
      if (pL != null && pR != null && pTip != null) {
        final spire = Path()
          ..moveTo(pL.pt.dx, pL.pt.dy)
          ..lineTo(pTip.pt.dx, pTip.pt.dy)
          ..lineTo(pR.pt.dx, pR.pt.dy)
          ..close();
        _fillPaint.color = theme.applyFog(theme.shade(roofSlate), pCenter.depth);
        canvas.drawPath(spire, _fillPaint);
      }
    }));
  }

  void _addDelftCanalBridge(List<RenderItem3D> items, double x) {
    final pCenter = project(Vec3(x, 3.8, 0));
    if (pCenter == null) return;
    final halfW = _shoreZ + 0.5;

    items.add(RenderItem3D(pCenter.depth, (canvas) {
      const brick = Color(0xFF944838);
      const stoneKey = Color(0xFFD6C7B2);
      const railDark = Color(0xFF1E293B);

      final pL = project(Vec3(x, 2.2, -halfW));
      final pMid = project(Vec3(x, 5.2, 0));
      final pR = project(Vec3(x, 2.2, halfW));
      final pLTop = project(Vec3(x, 3.5, -halfW));
      final pMidTop = project(Vec3(x, 6.4, 0));
      final pRTop = project(Vec3(x, 3.5, halfW));
      if (pL == null || pMid == null || pR == null || pLTop == null || pMidTop == null || pRTop == null) {
        return;
      }

      // Tablier et arche en briques
      final arch = Path()
        ..moveTo(pLTop.pt.dx, pLTop.pt.dy)
        ..quadraticBezierTo(pMidTop.pt.dx, pMidTop.pt.dy, pRTop.pt.dx, pRTop.pt.dy)
        ..lineTo(pR.pt.dx, pR.pt.dy)
        ..quadraticBezierTo(pMid.pt.dx, pMid.pt.dy, pL.pt.dx, pL.pt.dy)
        ..close();
      _fillPaint.color = theme.applyFog(theme.shade(brick), pCenter.depth);
      canvas.drawPath(arch, _fillPaint);

      // Clé de voûte en pierre claire au sommet de l'arche
      final keyR = (pMid.scale * 0.65).clamp(2.0, 7.0);
      _fillPaint.color = theme.applyFog(theme.shade(stoneKey), pCenter.depth);
      canvas.drawRect(
        Rect.fromCenter(center: pMid.pt, width: keyR * 1.1, height: keyR * 1.4),
        _fillPaint,
      );

      // Garde-corps sombre en fer forgé
      final pLRail = project(Vec3(x, 4.4, -halfW));
      final pMidRail = project(Vec3(x, 7.3, 0));
      final pRRail = project(Vec3(x, 4.4, halfW));
      if (pLRail != null && pMidRail != null && pRRail != null) {
        final railPath = Path()
          ..moveTo(pLRail.pt.dx, pLRail.pt.dy)
          ..quadraticBezierTo(pMidRail.pt.dx, pMidRail.pt.dy, pRRail.pt.dx, pRRail.pt.dy);
        _strokePaint
          ..color = theme.applyFog(theme.shade(railDark), pCenter.depth)
          ..strokeWidth = (pCenter.scale * 0.14).clamp(1.2, 3.0)
          ..strokeCap = StrokeCap.butt;
        canvas.drawPath(railPath, _strokePaint);
      }
    }));
  }

  void _addDelftCanalBoat(List<RenderItem3D> items, double x, double z) {
    final p = project(Vec3(x + 3.5, 0.45, z));
    if (p == null) return;
    items.add(RenderItem3D(p.depth, (canvas) {
      _drawQuad3D(
        canvas,
        Vec3(x, 0.08, z),
        Vec3(x + 7.2, 0.08, z),
        Vec3(x + 6.4, 0.72, z),
        Vec3(x + 0.8, 0.72, z),
        theme.shade(const Color(0xFF4A2E20)),
        strokeColor: Colors.black.withOpacity(0.25),
      );
      _drawQuad3D(
        canvas,
        Vec3(x + 2.0, 0.72, z),
        Vec3(x + 5.2, 0.72, z),
        Vec3(x + 5.0, 1.15, z),
        Vec3(x + 2.2, 1.15, z),
        theme.shade(const Color(0xFFE8DFD1)),
      );
    }));
  }

  void _collectSpectatorsAndFinishZone(List<RenderItem3D> items) {
    final finishX = targetDistance > 0 ? targetDistance.toDouble() : 2000.0;
    const crowdColors = [
      Color(0xFFEF4444),
      Color(0xFF3B82F6),
      Color(0xFFF59E0B),
      Color(0xFF10B981),
      Color(0xFFEC4899),
      Color(0xFFF8FAFC),
    ];

    // 1. Tribunes & tentes événementielles à l'approche de l'arrivée (toutes qualités)
    for (final gx in [finishX - 42.0, finishX - 16.0]) {
      if (gx < camPos.x - 20 || gx > camPos.x + 230) continue;
      for (final side in [-1.0, 1.0]) {
        final gz = side * (_shoreZ + 2.8);
        final gp = project(Vec3(gx, 2.0, gz));
        if (gp != null) {
          items.add(RenderItem3D(gp.depth, (canvas) {
            final stand = theme.shade(const Color(0xFF334155));
            final standSide = theme.shade(const Color(0xFF1E293B));
            final canopy = theme.shade(const Color(0xFFE11D48));
            _drawBox3D(
              canvas,
              x0: gx - 8.5,
              x1: gx + 8.5,
              y0: 1.35,
              y1: 4.15,
              zFront: gz - 2.0,
              zBack: gz + 2.0,
              side: side,
              frontColor: stand,
              sideColor: standSide,
              topColor: canopy,
            );
          }));
        }
        // Spectateurs denses devant la tribune (posés fermement sur la berge à y=1.35)
        final count = quality == Regatta3DQuality.eco ? 4 : 7;
        for (int i = 0; i < count; i++) {
          _addSpectatorPerson(
            items,
            x: gx - 7.0 + i * (14.0 / count),
            y: 1.35,
            z: side * (_shoreZ + 0.9),
            shirt: crowdColors[(i + (side > 0 ? 2 : 0)) % crowdColors.length],
            phase: i * 0.9,
          );
        }
      }
    }

    // 2. Groupes de spectateurs répartis le long des berges (Équilibré / Ultra)
    if (quality == Regatta3DQuality.eco) return;
    final step = quality == Regatta3DQuality.ultra ? 26.0 : 42.0;
    final startX = ((camPos.x - 15) / step).floor() * step;
    final endX = camPos.x + 190;
    for (double sx = startX; sx <= endX; sx += step) {
      if ((sx - finishX).abs() < 48) continue;
      final idx = (sx / step).round();
      final side = idx.isEven ? -1.0 : 1.0;
      final groupSize = quality == Regatta3DQuality.ultra ? 3 : 2;
      for (int g = 0; g < groupSize; g++) {
        _addSpectatorPerson(
          items,
          x: sx + g * 1.4,
          y: 1.35,
          z: side * (_shoreZ + 1.15),
          shirt: crowdColors[(idx.abs() + g) % crowdColors.length],
          phase: idx * 0.7 + g,
        );
      }
    }
  }

  void _addSpectatorPerson(
    List<RenderItem3D> items, {
    required double x,
    required double y,
    required double z,
    required Color shirt,
    required double phase,
  }) {
    final pFoot = project(Vec3(x, y, z));
    final pHead = project(Vec3(x, y + 1.65, z));
    if (pFoot == null || pHead == null) return;
    // Dessiné après le tronçon de quai sur lequel il se tient (trié sur son milieu).
    final quayCap = _quayCap;
    final sortDepth = quayCap == null ? pFoot.depth : pFoot.depth - 18.0;

    void drawPerson(Canvas canvas) {
      // Hauteur suivant la perspective, pour rester à l'échelle du parapet.
      final h = (pFoot.pt.dy - pHead.pt.dy).abs().clamp(4.0, 110.0);
      final w = (h * 0.36).clamp(1.8, 40.0);
      final fogShirt = theme.applyFog(theme.shade(shirt), pFoot.depth);
      final fogHead =
          theme.applyFog(theme.shade(const Color(0xFFF3C6A5)), pFoot.depth);

      if (_ultra && h > 9) {
        Ultra3DDetails.spectator(
          canvas,
          foot: pFoot.pt,
          height: h,
          shirt: fogShirt,
          skin: fogHead,
          cheer: 0.5 + 0.5 * math.sin(elapsed * 5.2 + phase),
          sunSide: _sunSide,
        );
        return;
      }

      // Corps
      _fillPaint.color = fogShirt;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            pFoot.pt.dx - w * 0.5,
            pHead.pt.dy + h * 0.28,
            w,
            h * 0.72,
          ),
          const Radius.circular(2),
        ),
        _fillPaint,
      );
      // Tête
      _fillPaint.color = fogHead;
      canvas.drawCircle(
        Offset(pFoot.pt.dx, pHead.pt.dy + h * 0.16),
        (w * 0.36).clamp(1.2, 14.0),
        _fillPaint,
      );
      // Bras levés qui encouragent
      final cheer = 0.5 + 0.5 * math.sin(elapsed * 5.2 + phase);
      final armY = pHead.pt.dy + h * (0.38 - 0.28 * cheer);
      _strokePaint
        ..color = fogShirt
        ..strokeWidth = (w * 0.26).clamp(1.0, 10.0);
      canvas.drawLine(
        Offset(pFoot.pt.dx - w * 0.4, pHead.pt.dy + h * 0.38),
        Offset(pFoot.pt.dx - w * 0.85, armY),
        _strokePaint,
      );
      canvas.drawLine(
        Offset(pFoot.pt.dx + w * 0.4, pHead.pt.dy + h * 0.38),
        Offset(pFoot.pt.dx + w * 0.85, armY),
        _strokePaint,
      );
    }

    items.add(RenderItem3D(sortDepth, (canvas) {
      drawPerson(canvas);
      if (quayCap == null || pFoot.depth >= 155) return;
      // Le parapet passe devant les jambes : la personne est derrière le muret.
      final zFace = (z >= 0 ? 1.0 : -1.0) * (_shoreZ + 0.08);
      _drawQuad3D(
        canvas,
        Vec3(x - 0.7, 1.35, zFace),
        Vec3(x + 0.7, 1.35, zFace),
        Vec3(x + 0.7, 2.02, zFace),
        Vec3(x - 0.7, 2.02, zFace),
        _faceShade(Color.lerp(quayCap, Colors.white, 0.14)!, Vec3(0, 0, z >= 0 ? -1.0 : 1.0), 1.02),
      );
      _drawQuad3D(
        canvas,
        Vec3(x - 0.7, 2.02, zFace),
        Vec3(x + 0.7, 2.02, zFace),
        Vec3(x + 0.7, 2.16, zFace),
        Vec3(x - 0.7, 2.16, zFace),
        _faceShade(Color.lerp(quayCap, Colors.white, 0.28)!, const Vec3(0, 1, 0), 1.08),
      );
    }));
  }
}
