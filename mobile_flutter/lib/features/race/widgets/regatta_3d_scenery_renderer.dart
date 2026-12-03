import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/regatta_preferences.dart';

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
  final Color skyHorizon;
  final Color sunColor;
  final Vec3 sunDir;
  final Color waterDeep;
  final Color waterShallow;
  final Color mountainColor;
  final Color treeDark;
  final Color treeLight;
  final bool isNight;
  final bool isSunset;
  final double lightFactor; // 1.0 day, 0.72 morning, 0.58 sunset, 0.28 night

  const LightingTheme3D({
    required this.skyTop,
    required this.skyHorizon,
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
  });

  bool get lightsOn => isNight || isSunset;

  Color shade(Color c, [double boost = 1.0]) {
    final f = (lightFactor * boost).clamp(0.16, 1.15);
    return Color.fromARGB(
      c.alpha,
      (c.red * f).round().clamp(0, 255),
      (c.green * f).round().clamp(0, 255),
      (c.blue * f).round().clamp(0, 255),
    );
  }

  factory LightingTheme3D.from(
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
    }

    return LightingTheme3D(
      skyTop: skyTop,
      skyHorizon: skyHorizon,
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

  const Regatta3DSceneryRenderer({
    required this.scenery,
    required this.quality,
    required this.theme,
    required this.project,
    required this.camPos,
    required this.maxLanes,
    required this.elapsed,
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
      final twinkle = 0.45 + 0.55 * math.sin(elapsed * 2.2 + i * 1.7);
      final r = (i % 5 == 0) ? 1.5 : 0.95;
      canvas.drawCircle(
        Offset(sx, sy),
        r,
        Paint()..color = Colors.white.withOpacity(0.75 * twinkle),
      );
    }

    // Halo urbain doux à l'horizon pour les villes la nuit
    if (scenery != Regatta3DScenery.nature) {
      final glowRect = Rect.fromLTWH(0, horizonY - 46, size.width, 48);
      final glowColor = scenery == Regatta3DScenery.cairo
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
    }
  }

  // ===========================================================================
  // HORIZON BACKDROPS
  // ===========================================================================

  void _drawNatureMountains(Canvas canvas, Size size, double horizonY) {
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

  // ===========================================================================
  // 3D GEOMETRY HELPERS
  // ===========================================================================

  void _drawQuad3D(Canvas canvas, Vec3 a, Vec3 b, Vec3 c, Vec3 d, Color color,
      {Color? strokeColor, double strokeWidth = 0.8}) {
    final pa = project(a);
    final pb = project(b);
    final pc = project(c);
    final pd = project(d);
    if (pa == null || pb == null || pc == null || pd == null) return;
    final path = Path()
      ..moveTo(pa.pt.dx, pa.pt.dy)
      ..lineTo(pb.pt.dx, pb.pt.dy)
      ..lineTo(pc.pt.dx, pc.pt.dy)
      ..lineTo(pd.pt.dx, pd.pt.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    if (strokeColor != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = strokeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );
    }
  }

  /// Dessine un bâtiment 3D (face avant vers l'eau + face latérale + toit + fenêtres)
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
    bool glassTower = false,
    bool archedWindows = false,
    bool rooftopWaterTower = false,
  }) {
    final centerProj = project(Vec3(x + lengthX * 0.5, heightY * 0.4, zFront));
    if (centerProj == null) return;
    final zBack = zFront + side * depthZ;
    final roofH = mansardRoof ? heightY * 0.22 : 0.0;
    final wallTop = heightY - roofH;

    items.add(RenderItem3D(centerProj.depth, (canvas) {
      // Face latérale visible (tournée vers la caméra en arrière -X)
      _drawQuad3D(
        canvas,
        Vec3(x, 0, zFront),
        Vec3(x, wallTop, zFront),
        Vec3(x, wallTop, zBack),
        Vec3(x, 0, zBack),
        theme.shade(sideColor, 0.88),
      );

      // Face principale donnant sur le fleuve
      _drawQuad3D(
        canvas,
        Vec3(x, 0, zFront),
        Vec3(x + lengthX, 0, zFront),
        Vec3(x + lengthX, wallTop, zFront),
        Vec3(x, wallTop, zFront),
        theme.shade(frontColor),
        strokeColor: Colors.black.withOpacity(0.18),
        strokeWidth: 0.7,
      );

      // Toit (mansarde parisienne ou corniche plate)
      if (mansardRoof) {
        _drawQuad3D(
          canvas,
          Vec3(x, wallTop, zFront),
          Vec3(x + lengthX, wallTop, zFront),
          Vec3(x + lengthX - 0.6, heightY, zFront + side * 1.6),
          Vec3(x + 0.6, heightY, zFront + side * 1.6),
          theme.shade(roofColor),
        );
      } else {
        _drawQuad3D(
          canvas,
          Vec3(x, wallTop, zFront),
          Vec3(x + lengthX, wallTop, zFront),
          Vec3(x + lengthX, wallTop + 0.45, zFront),
          Vec3(x, wallTop + 0.45, zFront),
          theme.shade(roofColor),
        );
      }

      // Fenêtres détaillées (selon distance et qualité)
      if (centerProj.depth < 175 &&
          (quality != Regatta3DQuality.eco || centerProj.depth < 90)) {
        final floors = (wallTop / (glassTower ? 3.2 : 3.5)).floor().clamp(1, glassTower ? 12 : 5);
        final cols = (lengthX / (glassTower ? 2.6 : 3.4)).floor().clamp(1, 6);
        final stepY = (wallTop - 1.6) / floors;
        final stepX = (lengthX - 1.4) / cols;

        for (int f = 0; f < floors; f++) {
          final wy0 = 1.2 + f * stepY;
          final wy1 = wy0 + stepY * (glassTower ? 0.68 : 0.56);
          for (int c = 0; c < cols; c++) {
            final wx0 = x + 0.7 + c * stepX;
            final wx1 = wx0 + stepX * (glassTower ? 0.72 : 0.54);
            final lit = ((seed + f * 7 + c * 13) % 5) < (theme.isNight ? 3 : 2);
            final Color winColor;
            if (theme.lightsOn && lit) {
              winColor = glassTower
                  ? (((seed + f + c) % 3 == 0)
                      ? const Color(0xFFB3E5FC)
                      : const Color(0xFFFFE082))
                  : const Color(0xFFFFD57A);
            } else if (glassTower) {
              winColor = theme.shade(const Color(0xFF456D8A), 1.05);
            } else {
              winColor = theme.shade(const Color(0xFF1F2B38), 0.9);
            }

            _drawQuad3D(
              canvas,
              Vec3(wx0, wy0, zFront - side * 0.04),
              Vec3(wx1, wy0, zFront - side * 0.04),
              Vec3(wx1, wy1, zFront - side * 0.04),
              Vec3(wx0, wy1, zFront - side * 0.04),
              winColor,
            );
            if (archedWindows && f == 0) {
              // Petit linteau clair vénitien/parisien
              final pL = project(Vec3(wx0, wy1 + 0.15, zFront - side * 0.05));
              final pR = project(Vec3(wx1, wy1 + 0.15, zFront - side * 0.05));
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
      }

      // Château d'eau typique sur les toits de New York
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

  /// Quai continu en pierre le long de la berge + lampadaires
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
    final zEdge = side * _shoreZ;
    final pCenter = project(Vec3(x + lengthX * 0.5, 0.8, zEdge));
    if (pCenter == null) return;

    items.add(RenderItem3D(pCenter.depth, (canvas) {
      // Mur de quai vertical
      _drawQuad3D(
        canvas,
        Vec3(x, -0.1, zEdge),
        Vec3(x + lengthX, -0.1, zEdge),
        Vec3(x + lengthX, 1.35, zEdge),
        Vec3(x, 1.35, zEdge),
        theme.shade(stoneColor),
      );
      // Promenade supérieure
      _drawQuad3D(
        canvas,
        Vec3(x, 1.35, zEdge),
        Vec3(x + lengthX, 1.35, zEdge),
        Vec3(x + lengthX, 1.35, zEdge + side * 4.5),
        Vec3(x, 1.35, zEdge + side * 4.5),
        theme.shade(capColor),
      );

      // Lampadaire urbain + reflet lumineux sur l'eau la nuit
      if (withLamp && pCenter.depth < 165) {
        final lx = x + lengthX * 0.5;
        final lz = zEdge + side * 0.7;
        final pBase = project(Vec3(lx, 1.35, lz));
        final pTop = project(Vec3(lx, 5.2, lz));
        if (pBase != null && pTop != null) {
          canvas.drawLine(
            pBase.pt,
            pTop.pt,
            Paint()
              ..color = theme.shade(const Color(0xFF1F2B28), 0.9)
              ..strokeWidth = (pBase.scale * 0.12).clamp(1.0, 2.8),
          );
          final r = (pTop.scale * 0.22).clamp(1.8, 5.5);
          if (theme.lightsOn) {
            canvas.drawCircle(
              pTop.pt,
              r * 2.6,
              Paint()..color = lampColor.withOpacity(0.24),
            );
            canvas.drawCircle(pTop.pt, r, Paint()..color = lampColor);

            // Reflet dans l'eau
            final pRefl = project(Vec3(lx, 0.0, zEdge - side * 1.4));
            if (pRefl != null && quality != Regatta3DQuality.eco) {
              canvas.drawOval(
                Rect.fromCenter(
                  center: pRefl.pt,
                  width: r * 2.4,
                  height: r * 5.2,
                ),
                Paint()..color = lampColor.withOpacity(0.18),
              );
            }
          } else {
            canvas.drawCircle(
              pTop.pt,
              r * 0.85,
              Paint()..color = const Color(0xFFE0E7EE),
            );
          }
        }
      }
    }));
  }

  // ===========================================================================
  // 1. NATURE (DÉCOR CLASSIQUE CONSERVÉ)
  // ===========================================================================

  void _collectNatureScenery(List<RenderItem3D> items) {
    final step = quality == Regatta3DQuality.eco
        ? 36.0
        : (quality == Regatta3DQuality.ultra ? 16.0 : 24.0);
    final startX = ((camPos.x - 20) / step).floor() * step;
    final endX = camPos.x + 220;

    final shoreBaseZ = maxLanes * 6.5 * 0.5 + 8.0;
    for (double tx = startX; tx <= endX; tx += step) {
      for (final side in [-1.0, 1.0]) {
        final tz = side * (shoreBaseZ + ((tx.abs() * 7) % 14));
        final base = project(Vec3(tx, 0, tz));
        final top = project(Vec3(tx, 7.5 + ((tx.abs() * 3) % 4), tz));
        if (base == null || top == null) continue;
        final h = (base.pt.dy - top.pt.dy).abs();
        if (h < 3) continue;
        items.add(RenderItem3D(base.depth, (canvas) {
          final trunkW = (h * 0.11).clamp(1.2, 6.0);
          canvas.drawLine(
            base.pt,
            Offset(base.pt.dx, base.pt.dy - h * 0.32),
            Paint()
              ..color = theme.shade(const Color(0xFF4E342E))
              ..strokeWidth = trunkW,
          );
          final foliage = Path()
            ..moveTo(top.pt.dx, top.pt.dy)
            ..lineTo(base.pt.dx - h * 0.34, base.pt.dy - h * 0.25)
            ..lineTo(base.pt.dx + h * 0.34, base.pt.dy - h * 0.25)
            ..close();
          canvas.drawPath(
            foliage,
            Paint()..color = side > 0 ? theme.treeLight : theme.treeDark,
          );
        }));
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

    // Monuments emblématiques jalonnant le parcours :
    // Tour Eiffel tous les 500m (x = 180, 680, 1180...)
    final firstEiffel = ((camPos.x - 40) / 500).floor() * 500 + 180;
    for (double ex = firstEiffel.toDouble(); ex <= camPos.x + 260; ex += 500) {
      if (ex < camPos.x - 30) continue;
      _addEiffelTower(items, ex, -(_shoreZ + 18.0));
    }

    // Notre-Dame de Paris tous les 500m en quinconce (x = 420, 920...)
    final firstND = ((camPos.x - 40) / 500).floor() * 500 + 420;
    for (double nx = firstND.toDouble(); nx <= camPos.x + 260; nx += 500) {
      if (nx < camPos.x - 30) continue;
      _addNotreDame(items, nx, _shoreZ + 12.0);
    }

    // Ponts parisiens en pierre à arches (tous les 340m)
    final firstBridge = ((camPos.x - 20) / 340).ceil() * 340;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 240; bx += 340) {
      if (bx <= 40) continue;
      _addParisBridge(items, bx);
    }

    _collectBirds(items);
  }

  void _addRoundTree(List<RenderItem3D> items, double x, double z, double h) {
    final base = project(Vec3(x, 1.35, z));
    final top = project(Vec3(x, 1.35 + h, z));
    if (base == null || top == null) return;
    final pxH = (base.pt.dy - top.pt.dy).abs();
    if (pxH < 3) return;
    items.add(RenderItem3D(base.depth, (canvas) {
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
          rooftopWaterTower: !isGlass && idx % 2 == 0,
        );
      }
    }

    // Statue de la Liberté (tous les 550m, côté gauche)
    final firstLiberty = ((camPos.x - 40) / 550).floor() * 550 + 210;
    for (double lx = firstLiberty.toDouble(); lx <= camPos.x + 260; lx += 550) {
      if (lx < camPos.x - 30) continue;
      _addStatueOfLiberty(items, lx, -(_shoreZ + 8.5));
    }

    // Empire State Building / One WTC (tous les 550m, côté droit)
    final firstESB = ((camPos.x - 40) / 550).floor() * 550 + 380;
    for (double ex = firstESB.toDouble(); ex <= camPos.x + 260; ex += 550) {
      if (ex < camPos.x - 30) continue;
      _addEmpireState(items, ex, _shoreZ + 14.0);
    }

    // Pont de Brooklyn (tous les 420m)
    final firstBridge = ((camPos.x - 20) / 420).ceil() * 420;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 260; bx += 420) {
      if (bx <= 50) continue;
      _addBrooklynBridge(items, bx);
    }

    _collectBirds(items);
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
          archedWindows: true,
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

    // Campanile & Dômes de Saint-Marc (tous les 480m)
    final firstSanMarco = ((camPos.x - 40) / 480).floor() * 480 + 200;
    for (double sx = firstSanMarco.toDouble(); sx <= camPos.x + 250; sx += 480) {
      if (sx < camPos.x - 30) continue;
      _addSanMarcoCampanile(items, sx, -(_shoreZ + 12.0));
    }

    // Pont du Rialto (tous les 330m)
    final firstRialto = ((camPos.x - 20) / 330).ceil() * 330;
    for (double rx = firstRialto.toDouble(); rx <= camPos.x + 240; rx += 330) {
      if (rx <= 40) continue;
      _addRialtoBridge(items, rx);
    }

    _collectBirds(items);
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
        );

        // Palmiers-dattiers le long de la Corniche
        _addPalmTree(items, x + step * 0.5, side * (_shoreZ + 2.0), 8.2 + (idx.abs() % 3), side);

        // Felouque traditionnelle à voile latine blanche
        if ((idx + (side > 0 ? 2 : 0)) % 5 == 0 && quality != Regatta3DQuality.eco) {
          _addFelucca(items, x + 5.0, side * (_shoreZ - 2.2));
        }
      }
    }

    // Mosquée à dômes & minarets élancés (tous les 460m, côté gauche)
    final firstMosque = ((camPos.x - 40) / 460).floor() * 460 + 170;
    for (double mx = firstMosque.toDouble(); mx <= camPos.x + 260; mx += 460) {
      if (mx < camPos.x - 30) continue;
      _addCairoMosque(items, mx, -(_shoreZ + 14.0));
    }

    // Tour du Caire en treillis (tous les 460m, côté droit)
    final firstTower = ((camPos.x - 40) / 460).floor() * 460 + 360;
    for (double tx = firstTower.toDouble(); tx <= camPos.x + 260; tx += 460) {
      if (tx < camPos.x - 30) continue;
      _addCairoTower(items, tx, _shoreZ + 14.0);
    }

    // Pont du Nil (style Qasr El Nil, tous les 400m)
    final firstBridge = ((camPos.x - 20) / 400).ceil() * 400;
    for (double bx = firstBridge.toDouble(); bx <= camPos.x + 250; bx += 400) {
      if (bx <= 50) continue;
      _addParisBridge(items, bx); // Même élégante structure en pierre & lampadaires
    }

    _collectBirds(items);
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
}
