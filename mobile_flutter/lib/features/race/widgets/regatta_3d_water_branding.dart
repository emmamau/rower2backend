import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/regatta_preferences.dart';
import 'regatta_3d_scenery_renderer.dart';
import 'regatta_3d_water_ultra_renderer.dart';

/// Bande rectangulaire immergée sur le plan d'eau (Y = 0) pour afficher
/// le brand `rowerrace.com` et le logo circulaire en filigrane (Option A).
class SubmergedBrandingBand {
  final double startX;
  final double endX;
  final double halfWidthZ;
  final bool isFinish;

  /// `true` pour le logo seul, `false` pour l'inscription `rowerrace.com`.
  final bool isLogo;
  final double centerZ;

  const SubmergedBrandingBand({
    required this.startX,
    required this.endX,
    required this.halfWidthZ,
    required this.isFinish,
    this.isLogo = false,
    this.centerZ = 0.0,
  });

  double get depthM => endX - startX;
  double get centerX => (startX + endX) * 0.5;
  double get widthM => halfWidthZ * 2.0;

  /// Zone de l'atlas de texture peinte sur cette bande.
  Rect get textureRect => isLogo
      ? SubmergedWaterBrandingCache.logoTextureRect
      : SubmergedWaterBrandingCache.textTextureRect;
}

/// Calcule les bandes immergées sur les trois couloirs centraux :
/// au départ `rowerrace.com` puis le logo plus loin, à l'arrivée l'inverse.
///
/// S'adapte automatiquement aux courses très courtes pour éviter tout chevauchement.
List<SubmergedBrandingBand> computeSubmergedBrandingBands({
  required int targetDistance,
  required int maxLanes,
  double laneWidth = 6.5,
}) {
  final safeLanes = maxLanes > 0 ? maxLanes : 8;
  final safeDist = targetDistance > 0 ? targetDistance.toDouble() : 0.0;

  // Trois couloirs entiers, calés sur les lignes d'eau et au plus près de l'axe
  final spanLanes = math.min(3, safeLanes);
  final firstLane = (safeLanes - spanLanes) ~/ 2;
  final centerZ = (firstLane + spanLanes * 0.5 - safeLanes * 0.5) * laneWidth;
  final halfWidthZ = spanLanes * laneWidth * 0.5 - 0.5;

  const double startGapM = 4.0;
  const double finishGapM = 4.0;
  const double textLenM = 14.0;
  const double logoGapM = 12.0;
  const double logoLenM = 14.0;
  const double pairLenM = textLenM + logoGapM + logoLenM;

  // Courses courtes : réduire les deux paires pour qu'elles tiennent entre les lignes
  final scale = safeDist <= 0.0
      ? 1.0
      : ((safeDist - startGapM - finishGapM - 2.0) / (pairLenM * 2))
          .clamp(0.0, 1.0)
          .toDouble();

  SubmergedBrandingBand text(double startX, double len, bool isFinish) =>
      SubmergedBrandingBand(
        startX: startX,
        endX: startX + len,
        halfWidthZ: halfWidthZ,
        centerZ: centerZ,
        isFinish: isFinish,
      );

  // Le logo reste rond : autant de largeur que de profondeur
  SubmergedBrandingBand logo(double startX, double len, bool isFinish) {
    final side = math.min(len, halfWidthZ * 2);
    return SubmergedBrandingBand(
      startX: startX + (len - side) * 0.5,
      endX: startX + (len + side) * 0.5,
      halfWidthZ: side * 0.5,
      centerZ: centerZ,
      isFinish: isFinish,
      isLogo: true,
    );
  }

  // Trop court pour deux éléments lisibles : le texte seul au départ
  if (scale < 0.3) {
    final endX = math.max(startGapM + 4.0, safeDist * 0.55);
    return [text(startGapM, endX - startGapM, false)];
  }

  final textLen = textLenM * scale;
  final logoLen = logoLenM * scale;
  final gap = logoGapM * scale;

  final bands = [
    text(startGapM, textLen, false),
    logo(startGapM + textLen + gap, logoLen, false),
  ];
  if (safeDist > 0.0) {
    final finishEnd = safeDist - finishGapM;
    bands.addAll([
      logo(finishEnd - textLen - gap - logoLen, logoLen, true),
      text(finishEnd - textLen, textLen, true),
    ]);
  }
  return bands;
}

/// Vérifie rapidement si la bande est potentiellement visible depuis `camX`.
bool isBrandingBandVisible({
  required SubmergedBrandingBand band,
  required double camX,
  double maxViewDist = 240.0,
  double behindMargin = 22.0,
}) {
  return band.endX >= (camX - behindMargin) && band.startX <= (camX + maxViewDist);
}

/// Calcule l'opacité réaliste du marquage immergé selon la clarté du décor,
/// la luminosité (jour/coucher/nuit) et l'angle de caméra.
double computeSubmergedBrandingOpacity({
  required Regatta3DScenery scenery,
  required LightingTheme3D theme,
  required Regatta3DCameraMode cameraMode,
}) {
  final optical = WaterOpticalProfile3D.forScenery(scenery, theme);
  // Clarté 0.38 (Londres) -> ~0.19 ; clarté 0.78 (Istanbul) -> ~0.29
  double opacity = 0.10 + (optical.clarity.clamp(0.25, 1.0) * 0.24);
  if (theme.isNight) {
    opacity *= 0.78;
  } else if (theme.isSunset) {
    opacity *= 0.90;
  }
  if (cameraMode == Regatta3DCameraMode.firstPerson) {
    opacity *= 0.72;
  }
  return opacity.clamp(0.11, 0.32);
}

/// Ondulation de réfraction aquatique subtile (0 en mode Éco / throttle perf).
Offset computeBrandingRippleOffset({
  required double x,
  required double z,
  required double elapsed,
  required bool enabled,
}) {
  if (!enabled) return Offset.zero;
  final dx = math.sin(elapsed * 1.9 + z * 0.18 + x * 0.14) * 0.16;
  final dz = math.cos(elapsed * 1.6 + x * 0.22 - z * 0.15) * 0.14;
  return Offset(dx, dz);
}

/// Convertit un indice de grille `(uNorm, vNorm)` en coordonnées monde `(x, z)`
/// garantissant la lecture gauche -> droite (`-Z` gauche, `+Z` droite, `v=0` loin, `v=1` proche).
Offset mapBrandingUvToWorldXZ({
  required SubmergedBrandingBand band,
  required double uNorm,
  required double vNorm,
}) {
  final x = band.endX - vNorm * band.depthM;
  final z = band.centerZ - band.halfWidthZ + uNorm * band.widthM;
  return Offset(x, z);
}

/// Cache hors-écran de l'atlas `rowerrace.com` (en haut) + logo circulaire (en bas).
class SubmergedWaterBrandingCache {
  static const String logoAssetPath = 'assets/images/rowerrace-logo.png';
  static const int textureWidth = 1024;
  static const int textureHeight = 640;
  static const Rect textTextureRect = Rect.fromLTWH(0, 0, 1024, 320);
  static const Rect logoTextureRect = Rect.fromLTWH(0, 320, 320, 320);

  ui.Image? _compositeImage;
  ui.ImageShader? _shader;
  bool _loading = false;
  bool _failed = false;
  bool _disposed = false;

  ui.Image? get image => _compositeImage;
  ui.ImageShader? get shader => _shader;
  bool get isReady => _compositeImage != null && _shader != null;

  Future<void> ensureLoaded({VoidCallback? onReady}) async {
    if (_disposed || isReady || _loading || _failed) return;
    _loading = true;
    ui.Image? logoImg;
    try {
      final data = await rootBundle.load(logoAssetPath);
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(),
        targetWidth: 288,
        targetHeight: 288,
      );
      final frame = await codec.getNextFrame();
      logoImg = frame.image;

      final built = _buildCompositeTexture(logoImg);
      if (_disposed) {
        built.dispose();
        return;
      }
      _compositeImage = built;
      _shader = ui.ImageShader(
        built,
        ui.TileMode.clamp,
        ui.TileMode.clamp,
        Float64List.fromList(const <double>[
          1.0, 0.0, 0.0, 0.0,
          0.0, 1.0, 0.0, 0.0,
          0.0, 0.0, 1.0, 0.0,
          0.0, 0.0, 0.0, 1.0,
        ]),
      );
      onReady?.call();
    } catch (_) {
      _failed = true;
    } finally {
      logoImg?.dispose();
      _loading = false;
    }
  }

  ui.Image _buildCompositeTexture(ui.Image logoImg) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, textureWidth.toDouble(), textureHeight.toDouble()),
    );
    final logoCenter = logoTextureRect.center;

    // 1. Logo circulaire RowerRace dans sa propre zone de l'atlas
    const double logoSize = 300.0;
    final logoRect = Rect.fromCenter(
      center: logoCenter,
      width: logoSize,
      height: logoSize,
    );
    canvas.save();
    canvas.clipPath(Path()..addOval(logoRect));
    canvas.drawImageRect(
      logoImg,
      Rect.fromLTWH(
        0,
        0,
        logoImg.width.toDouble(),
        logoImg.height.toDouble(),
      ),
      logoRect,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = FilterQuality.medium
        ..color = Colors.white.withOpacity(0.58),
    );
    canvas.restore();

    // 2. Halo circulaire discret autour du logo pour l'intégrer au fond marin
    canvas.drawCircle(
      logoCenter,
      logoSize * 0.505,
      Paint()
        ..isAntiAlias = true
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..color = const Color(0xFF00F0FF).withOpacity(0.42),
    );

    // 3. Inscription `rowerrace.com` étirée sur toute la largeur de sa zone
    const textLabel = 'rowerrace.com';
    final outlinePainter = TextPainter(
      text: TextSpan(
        text: textLabel,
        style: TextStyle(
          fontSize: 108,
          fontWeight: FontWeight.w900,
          letterSpacing: 8.0,
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 9.0
            ..strokeJoin = StrokeJoin.round
            ..color = const Color(0xFF041426).withOpacity(0.52),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final fillPainter = TextPainter(
      text: const TextSpan(
        text: textLabel,
        style: TextStyle(
          fontSize: 108,
          fontWeight: FontWeight.w900,
          letterSpacing: 8.0,
          color: Color(0xFFE6FCFF),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final textScale = (textTextureRect.width - 24) / fillPainter.width;
    canvas.save();
    canvas.translate(textTextureRect.center.dx, textTextureRect.center.dy);
    canvas.scale(textScale);
    final textOffset = Offset(
      -fillPainter.width * 0.5,
      -fillPainter.height * 0.5,
    );
    outlinePainter.paint(canvas, textOffset);
    fillPainter.paint(canvas, textOffset);
    canvas.restore();

    final picture = recorder.endRecording();
    final image = picture.toImageSync(textureWidth, textureHeight);
    picture.dispose();
    return image;
  }

  void dispose() {
    _disposed = true;
    _shader = null;
    _compositeImage?.dispose();
    _compositeImage = null;
  }
}

/// Projette et dessine les bandes immergées `rowerrace.com` + logo sur le fond de l'eau (Y = 0)
/// en utilisant un maillage `ui.Vertices` (1 seul draw call GPU par bande).
void drawSubmergedWaterBranding({
  required Canvas canvas,
  required SubmergedWaterBrandingCache cache,
  required Proj3D? Function(Vec3 p) project,
  required Vec3 camPos,
  required int targetDistance,
  required int maxLanes,
  required Regatta3DScenery scenery,
  required LightingTheme3D theme,
  required Regatta3DCameraMode cameraMode,
  required double elapsed,
  required bool enableRipple,
}) {
  final shader = cache.shader;
  if (!cache.isReady || shader == null) return;

  final bands = computeSubmergedBrandingBands(
    targetDistance: targetDistance,
    maxLanes: maxLanes,
  );
  if (bands.isEmpty) return;

  final baseOpacity = computeSubmergedBrandingOpacity(
    scenery: scenery,
    theme: theme,
    cameraMode: cameraMode,
  );

  // Teinte immergée légère vers la couleur d'eau du décor pour fondre le marquage sous la surface
  final underwaterTint = Color.lerp(
    Colors.white,
    Color.lerp(theme.waterShallow, const Color(0xFF80F5FF), 0.35)!,
    theme.isNight ? 0.42 : 0.28,
  )!;

  const int cols = 10;
  const int rows = 3;
  for (final band in bands) {
    if (!isBrandingBandVisible(band: band, camX: camPos.x)) continue;
    final tex = band.textureRect;

    final grid = List<Proj3D?>.filled((cols + 1) * (rows + 1), null);
    for (int r = 0; r <= rows; r++) {
      final vNorm = r / rows;
      for (int c = 0; c <= cols; c++) {
        final uNorm = c / cols;
        final worldXZ = mapBrandingUvToWorldXZ(
          band: band,
          uNorm: uNorm,
          vNorm: vNorm,
        );
        final ripple = computeBrandingRippleOffset(
          x: worldXZ.dx,
          z: worldXZ.dy,
          elapsed: elapsed,
          enabled: enableRipple,
        );
        grid[r * (cols + 1) + c] = project(
          Vec3(worldXZ.dx + ripple.dx, 0.0, worldXZ.dy + ripple.dy),
        );
      }
    }

    final positions = <Offset>[];
    final texCoords = <Offset>[];

    for (int r = 0; r < rows; r++) {
      final v0 = r / rows;
      final v1 = (r + 1) / rows;
      for (int c = 0; c < cols; c++) {
        final u0 = c / cols;
        final u1 = (c + 1) / cols;

        final pTL = grid[r * (cols + 1) + c];
        final pTR = grid[r * (cols + 1) + c + 1];
        final pBL = grid[(r + 1) * (cols + 1) + c];
        final pBR = grid[(r + 1) * (cols + 1) + c + 1];
        if (pTL == null || pTR == null || pBL == null || pBR == null) continue;

        final uvTL = Offset(tex.left + u0 * tex.width, tex.top + v0 * tex.height);
        final uvTR = Offset(tex.left + u1 * tex.width, tex.top + v0 * tex.height);
        final uvBL = Offset(tex.left + u0 * tex.width, tex.top + v1 * tex.height);
        final uvBR = Offset(tex.left + u1 * tex.width, tex.top + v1 * tex.height);

        // Triangle 1 : TL - TR - BR
        positions.add(pTL.pt);
        positions.add(pTR.pt);
        positions.add(pBR.pt);
        texCoords.add(uvTL);
        texCoords.add(uvTR);
        texCoords.add(uvBR);

        // Triangle 2 : TL - BR - BL
        positions.add(pTL.pt);
        positions.add(pBR.pt);
        positions.add(pBL.pt);
        texCoords.add(uvTL);
        texCoords.add(uvBR);
        texCoords.add(uvBL);
      }
    }

    if (positions.isEmpty) continue;

    final bandDepth = (Vec3(band.centerX, 0.0, 0.0) - camPos).length;
    final distFade = (1.0 - (bandDepth / 220.0)).clamp(0.0, 1.0);
    final effectiveOpacity = (baseOpacity * distFade).clamp(0.0, 0.34);
    if (effectiveOpacity <= 0.02) continue;

    final modulatedColor = Color.fromARGB(
      (effectiveOpacity * 255).round().clamp(0, 255),
      underwaterTint.red,
      underwaterTint.green,
      underwaterTint.blue,
    );

    final vertices = ui.Vertices(
      ui.VertexMode.triangles,
      positions,
      textureCoordinates: texCoords,
    );

    final paint = Paint()
      ..isAntiAlias = true
      ..filterQuality = FilterQuality.low
      ..shader = shader
      ..colorFilter = ColorFilter.mode(modulatedColor, BlendMode.modulate);

    canvas.drawVertices(vertices, BlendMode.srcOver, paint);
    vertices.dispose();
  }
}
