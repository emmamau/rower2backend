import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/regatta_preferences.dart';
import 'regatta_3d_scenery_renderer.dart';

/// Rendu 3D volumétrique des kayaks de course, pagayeurs articulés, pagaies
/// profilées, sillages translucides & éclaboussures avec LOD progressif à 3 niveaux.
/// Optimisé 60 FPS (réutilisation des Paint et Path, anti-aliasing explicite).
class Regatta3DBoatRenderer {
  final ProjectFn project;
  final LightingTheme3D theme;
  final Regatta3DQuality quality;
  final double elapsed;

  final Paint _fillPaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke;
  final Path _path = Path();

  Regatta3DBoatRenderer({
    required this.project,
    required this.theme,
    required this.quality,
    required this.elapsed,
  });

  /// Dessine le kayak en 3D et retourne la position écran de la tête (pour le badge).
  Offset? drawKayak3D(
    Canvas canvas, {
    required double x,
    required double z,
    required double bob,
    required double speedMs,
    required int watts,
    required double strokePhase,
    double driveSurge = 0.0,
    required bool isMe,
    required bool isAbandoned,
    required bool isBlinking,
    required double opacity,
    required KayakCustomization kayak,
    required double depth,
  }) {
    final lod0Max = quality == Regatta3DQuality.eco
        ? 24.0
        : (quality == Regatta3DQuality.ultra ? 48.0 : 38.0);
    final lod1Max = quality == Regatta3DQuality.eco ? 72.0 : 95.0;

    final int lod = depth < lod0Max ? 0 : (depth < lod1Max ? 1 : 2);
    final speedRatio = isAbandoned ? 0.0 : (speedMs / 5.5).clamp(0.0, 1.0);
    final powerRatio = isAbandoned ? 0.0 : (watts / 320.0).clamp(0.0, 1.0);
    final wakeEnergy = (math.max(speedRatio, powerRatio * 0.85) + driveSurge * 0.28).clamp(0.0, 1.25);

    if (lod == 2) {
      return _drawLod2Far(
        canvas,
        x: x,
        z: z,
        bob: bob,
        wakeEnergy: wakeEnergy,
        isMe: isMe,
        isAbandoned: isAbandoned,
        isBlinking: isBlinking,
        opacity: opacity,
        kayak: kayak,
        depth: depth,
      );
    }

    // 1. Sillage V translucide + éclaboussures de pales
    if (!isAbandoned) {
      _drawWakeAndSplashes(
        canvas,
        x: x,
        z: z,
        wakeEnergy: wakeEnergy,
        strokePhase: strokePhase,
        driveSurge: driveSurge,
        depth: depth,
        opacity: opacity,
        detailed: lod == 0,
      );
    }

    // 2. Ombre de contact sous la coque sur la surface de l'eau
    _drawWaterShadow(canvas, x: x, z: z, opacity: opacity, depth: depth);

    // 3. Coque volumétrique 3D (flancs ombragés, pontage, cockpit creusé, liserés)
    final deckCenter = _drawVolumetricHull(
      canvas,
      x: x,
      z: z,
      bob: bob,
      isMe: isMe,
      isAbandoned: isAbandoned,
      isBlinking: isBlinking,
      opacity: opacity,
      kayak: kayak,
      depth: depth,
      detailed: lod == 0,
    );
    if (deckCenter == null) return null;

    // 4. Pagayeur articulé & pagaie double profilée
    return _drawPaddlerAndPaddle(
      canvas,
      x: x,
      z: z,
      bob: bob,
      strokePhase: strokePhase,
      driveSurge: driveSurge,
      isMe: isMe,
      isAbandoned: isAbandoned,
      opacity: opacity,
      kayak: kayak,
      depth: depth,
      detailed: lod == 0,
      fallbackAnchor: deckCenter,
    );
  }

  void _drawWaterShadow(
    Canvas canvas, {
    required double x,
    required double z,
    required double opacity,
    required double depth,
  }) {
    final pBow = project(Vec3(x + 2.6, 0.01, z));
    final pStern = project(Vec3(x - 2.45, 0.01, z));
    final pL = project(Vec3(x + 0.1, 0.01, z - 0.44));
    final pR = project(Vec3(x + 0.1, 0.01, z + 0.44));
    if (pBow == null || pStern == null || pL == null || pR == null) return;

    final fogFade = (1.0 - (depth / 150.0)).clamp(0.15, 1.0);
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pL.pt.dx, pL.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pR.pt.dx, pR.pt.dy)
      ..close();
    _fillPaint.color = const Color(0xFF020B14).withOpacity(0.32 * opacity * fogFade);
    canvas.drawPath(_path, _fillPaint);
  }

  void _drawWakeAndSplashes(
    Canvas canvas, {
    required double x,
    required double z,
    required double wakeEnergy,
    required double strokePhase,
    double driveSurge = 0.0,
    required double depth,
    required double opacity,
    required bool detailed,
  }) {
    if (wakeEnergy < 0.03) return;
    final fogFade = (1.0 - (depth / 160.0)).clamp(0.0, 1.0);
    if (fogFade <= 0.04) return;

    final wakeLen = 5.2 + wakeEnergy * 9.2 + driveSurge * 2.2;
    final wakeHalfW = 0.92 + wakeEnergy * 1.65 + driveSurge * 0.35;
    final stern = project(Vec3(x - 2.35, 0.02, z));
    final wakeL = project(Vec3(x - 2.35 - wakeLen, 0.01, z - wakeHalfW));
    final wakeR = project(Vec3(x - 2.35 - wakeLen, 0.01, z + wakeHalfW));
    if (stern == null || wakeL == null || wakeR == null) return;

    // Cône translucide intérieur du sillage en V
    if (detailed) {
      final innerL = project(Vec3(x - 2.35 - wakeLen * 0.78, 0.015, z - wakeHalfW * 0.58));
      final innerR = project(Vec3(x - 2.35 - wakeLen * 0.78, 0.015, z + wakeHalfW * 0.58));
      if (innerL != null && innerR != null) {
        _path
          ..reset()
          ..moveTo(stern.pt.dx, stern.pt.dy)
          ..lineTo(wakeL.pt.dx, wakeL.pt.dy)
          ..lineTo(wakeR.pt.dx, wakeR.pt.dy)
          ..close();
        _fillPaint.color = const Color(0xFFE0F7FA)
            .withOpacity((0.06 + wakeEnergy * 0.14) * opacity * fogFade);
        canvas.drawPath(_path, _fillPaint);

        // Sillage central plus dense
        _path
          ..reset()
          ..moveTo(stern.pt.dx, stern.pt.dy)
          ..lineTo(innerL.pt.dx, innerL.pt.dy)
          ..lineTo(innerR.pt.dx, innerR.pt.dy)
          ..close();
        _fillPaint.color = Colors.white
            .withOpacity((0.08 + wakeEnergy * 0.16) * opacity * fogFade);
        canvas.drawPath(_path, _fillPaint);
      }

      // Chevrons d'écume animés dans le sillage
      final chevronCount = quality == Regatta3DQuality.ultra ? 4 : 3;
      _strokePaint
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      for (int i = 0; i < chevronCount; i++) {
        final phase = ((elapsed * (1.4 + wakeEnergy * 1.6) + i / chevronCount) % 1.0);
        final distBack = 2.6 + phase * (wakeLen * 0.85);
        final halfSpan = 0.28 + phase * (wakeHalfW * 0.85);
        final pC = project(Vec3(x - distBack + 0.55, 0.02, z));
        final pCL = project(Vec3(x - distBack, 0.02, z - halfSpan));
        final pCR = project(Vec3(x - distBack, 0.02, z + halfSpan));
        if (pC != null && pCL != null && pCR != null) {
          final alpha = (1.0 - phase) * (0.14 + wakeEnergy * 0.24) * opacity * fogFade;
          _strokePaint
            ..color = Colors.white.withOpacity(alpha)
            ..strokeWidth = (pC.scale * 0.09).clamp(0.8, 2.4);
          _path
            ..reset()
            ..moveTo(pCL.pt.dx, pCL.pt.dy)
            ..lineTo(pC.pt.dx, pC.pt.dy)
            ..lineTo(pCR.pt.dx, pCR.pt.dy);
          canvas.drawPath(_path, _strokePaint);
        }
      }
    }

    // Lignes d'écume latérales du V
    _strokePaint
      ..color = Colors.white.withOpacity((0.14 + wakeEnergy * 0.34) * opacity * fogFade)
      ..strokeWidth = (stern.scale * 0.12).clamp(1.0, 3.4)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(stern.pt, wakeL.pt, _strokePaint);
    canvas.drawLine(stern.pt, wakeR.pt, _strokePaint);

    // Ondes / éclaboussures aux pales selon la phase de coup de pagaie
    if (detailed && wakeEnergy > 0.08) {
      final sinP = math.sin(strokePhase);
      final absSin = sinP.abs();
      if (absSin > 0.32) {
        final bladeSide = sinP >= 0 ? 1.0 : -1.0;
        final splashX = x + 0.45 - math.cos(strokePhase).abs() * 0.55;
        final splashZ = z + bladeSide * 0.92;
        final pSplash = project(Vec3(splashX, 0.03, splashZ));
        if (pSplash != null) {
          final intensity = ((absSin - 0.32) / 0.68).clamp(0.0, 1.0) * wakeEnergy;
          final rx = (pSplash.scale * (0.34 + (1.0 - intensity) * 0.28)).clamp(3.0, 18.0);
          final ry = (rx * 0.36).clamp(1.4, 7.0);
          _strokePaint
            ..color = Colors.white.withOpacity(0.42 * intensity * opacity * fogFade)
            ..strokeWidth = (pSplash.scale * 0.06).clamp(0.8, 1.8);
          canvas.drawOval(
            Rect.fromCenter(center: pSplash.pt, width: rx * 2.0, height: ry * 2.0),
            _strokePaint,
          );
          // Gerbe de gouttelettes d'écume à l'entrée de la pale
          _fillPaint.color = const Color(0xFFE0F7FA)
              .withOpacity(0.62 * intensity * opacity * fogFade);
          final dropR = (pSplash.scale * 0.08).clamp(1.1, 3.2);
          for (int d = 0; d < 4; d++) {
            final angle = -2.5 + d * 0.65;
            final spread = (0.45 + (1.0 - intensity) * 0.75) * rx * 0.45;
            final dx = math.cos(angle) * spread * bladeSide;
            final dy = -ry * (0.55 + (d % 2) * 0.55) - intensity * dropR * 1.8;
            canvas.drawCircle(
              pSplash.pt.translate(dx, dy),
              dropR * (0.75 + (d % 2) * 0.35),
              _fillPaint,
            );
          }
        }
      }
    }
  }

  Offset? _drawVolumetricHull(
    Canvas canvas, {
    required double x,
    required double z,
    required double bob,
    required bool isMe,
    required bool isAbandoned,
    required bool isBlinking,
    required double opacity,
    required KayakCustomization kayak,
    required double depth,
    required bool detailed,
  }) {
    // Géométrie 3D effilée du kayak de course (proue pointue, maîtresse section, poupe effilée)
    final pBow = project(Vec3(x + 2.75, 0.26 + bob, z));
    final pStern = project(Vec3(x - 2.55, 0.22 + bob, z));
    final pBowKeel = project(Vec3(x + 2.35, 0.04 + bob, z));
    final pSternKeel = project(Vec3(x - 2.25, 0.04 + bob, z));

    final pForeL = project(Vec3(x + 1.35, 0.25 + bob, z - 0.24));
    final pForeR = project(Vec3(x + 1.35, 0.25 + bob, z + 0.24));
    final pMidL = project(Vec3(x + 0.05, 0.26 + bob, z - 0.36));
    final pMidR = project(Vec3(x + 0.05, 0.26 + bob, z + 0.36));
    final pAftL = project(Vec3(x - 1.25, 0.24 + bob, z - 0.23));
    final pAftR = project(Vec3(x - 1.25, 0.24 + bob, z + 0.23));

    final pMidKeelL = project(Vec3(x + 0.05, 0.04 + bob, z - 0.24));
    final pMidKeelR = project(Vec3(x + 0.05, 0.04 + bob, z + 0.24));

    final pDeckFore = project(Vec3(x + 1.15, 0.34 + bob, z));
    final pDeckMid = project(Vec3(x + 0.05, 0.37 + bob, z));
    final pDeckAft = project(Vec3(x - 1.15, 0.31 + bob, z));

    if (pBow == null ||
        pStern == null ||
        pForeL == null ||
        pForeR == null ||
        pMidL == null ||
        pMidR == null ||
        pAftL == null ||
        pAftR == null ||
        pDeckMid == null) {
      return null;
    }

    final baseHull = isAbandoned ? const Color(0xFFEF4444) : kayak.hullColor;
    final accentCol = isAbandoned ? const Color(0xFFFCA5A5) : kayak.glowColor;

    // Couleurs ombragées par normale directionnelle + brume atmosphérique
    final leftFlankCol = theme
        .applyFog(theme.faceShade(baseHull, const Vec3(0.0, -0.15, -1.0), 0.96), depth)
        .withOpacity(opacity);
    final rightFlankCol = theme
        .applyFog(theme.faceShade(baseHull, const Vec3(0.0, -0.15, 1.0), 0.96), depth)
        .withOpacity(opacity);
    final deckTopCol = theme
        .applyFog(theme.faceShade(baseHull, const Vec3(0.05, 1.0, 0.0), 1.08), depth)
        .withOpacity(opacity);
    final deckShadowCol = theme
        .applyFog(theme.faceShade(baseHull, const Vec3(-0.15, 0.8, 0.35), 0.88), depth)
        .withOpacity(opacity);

    // 1. Flancs immergés / ligne de flottaison (gauche et droit)
    if (pBowKeel != null && pSternKeel != null && pMidKeelL != null && pMidKeelR != null) {
      // Flanc gauche (Z-)
      _path
        ..reset()
        ..moveTo(pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pForeL.pt.dx, pForeL.pt.dy)
        ..lineTo(pMidL.pt.dx, pMidL.pt.dy)
        ..lineTo(pAftL.pt.dx, pAftL.pt.dy)
        ..lineTo(pStern.pt.dx, pStern.pt.dy)
        ..lineTo(pSternKeel.pt.dx, pSternKeel.pt.dy)
        ..lineTo(pMidKeelL.pt.dx, pMidKeelL.pt.dy)
        ..lineTo(pBowKeel.pt.dx, pBowKeel.pt.dy)
        ..close();
      _fillPaint.color = leftFlankCol;
      canvas.drawPath(_path, _fillPaint);

      // Flanc droit (Z+)
      _path
        ..reset()
        ..moveTo(pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pForeR.pt.dx, pForeR.pt.dy)
        ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
        ..lineTo(pAftR.pt.dx, pAftR.pt.dy)
        ..lineTo(pStern.pt.dx, pStern.pt.dy)
        ..lineTo(pSternKeel.pt.dx, pSternKeel.pt.dy)
        ..lineTo(pMidKeelR.pt.dx, pMidKeelR.pt.dy)
        ..lineTo(pBowKeel.pt.dx, pBowKeel.pt.dy)
        ..close();
      _fillPaint.color = rightFlankCol;
      canvas.drawPath(_path, _fillPaint);

      // Ligne de flottaison sombre discrète
      if (detailed) {
        _strokePaint
          ..color = const Color(0xFF0A1622).withOpacity(0.55 * opacity)
          ..strokeWidth = (pMidL.scale * 0.055).clamp(0.8, 2.0);
        canvas.drawLine(pBowKeel.pt, pMidKeelL.pt, _strokePaint);
        canvas.drawLine(pMidKeelL.pt, pSternKeel.pt, _strokePaint);
        canvas.drawLine(pBowKeel.pt, pMidKeelR.pt, _strokePaint);
        canvas.drawLine(pMidKeelR.pt, pSternKeel.pt, _strokePaint);
      }
    }

    // 2. Pontage supérieur bombé (polygone 8 sommets effilé)
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pForeL.pt.dx, pForeL.pt.dy)
      ..lineTo(pMidL.pt.dx, pMidL.pt.dy)
      ..lineTo(pAftL.pt.dx, pAftL.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pAftR.pt.dx, pAftR.pt.dy)
      ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
      ..lineTo(pForeR.pt.dx, pForeR.pt.dy)
      ..close();

    if (!isAbandoned && kayak.pattern == KayakPattern.gradient) {
      final gradCol = theme
          .applyFog(theme.faceShade(accentCol, const Vec3(0.05, 1.0, 0.0), 1.05), depth)
          .withOpacity(opacity);
      _fillPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [deckTopCol, gradCol],
      ).createShader(Rect.fromPoints(pStern.pt, pBow.pt));
      canvas.drawPath(_path, _fillPaint);
      _fillPaint.shader = null;
    } else {
      _fillPaint.color = deckTopCol;
      canvas.drawPath(_path, _fillPaint);
    }

    // Demi-pontage ombragé (crée l'arête centrale bombée du pont)
    if (pDeckFore != null && pDeckAft != null) {
      _path
        ..reset()
        ..moveTo(pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pDeckFore.pt.dx, pDeckFore.pt.dy)
        ..lineTo(pDeckMid.pt.dx, pDeckMid.pt.dy)
        ..lineTo(pDeckAft.pt.dx, pDeckAft.pt.dy)
        ..lineTo(pStern.pt.dx, pStern.pt.dy)
        ..lineTo(pAftR.pt.dx, pAftR.pt.dy)
        ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
        ..lineTo(pForeR.pt.dx, pForeR.pt.dy)
        ..close();
      _fillPaint.color = (!isAbandoned && kayak.pattern == KayakPattern.dualTone)
          ? theme
              .applyFog(theme.faceShade(accentCol, const Vec3(0.0, 0.85, 0.4), 0.96), depth)
              .withOpacity(opacity)
          : deckShadowCol;
      canvas.drawPath(_path, _fillPaint);
    }

    // 3. Liseré / bande racing centrale + reflet spéculaire sur le pont avant
    if (!isAbandoned &&
        (kayak.pattern == KayakPattern.racingStripe ||
            kayak.pattern == KayakPattern.dualTone)) {
      _strokePaint
        ..color = theme.applyFog(accentCol, depth).withOpacity(0.92 * opacity)
        ..strokeWidth = (pMidL.scale * 0.085).clamp(1.2, 3.8)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pBow.pt, pDeckMid.pt, _strokePaint);
      canvas.drawLine(pDeckMid.pt, pStern.pt, _strokePaint);
    }

    if (detailed && pDeckFore != null) {
      // Reflet spéculaire fin sur l'arête de proue
      _strokePaint
        ..color = Colors.white.withOpacity(0.36 * opacity)
        ..strokeWidth = (pDeckFore.scale * 0.045).clamp(0.8, 1.8)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pBow.pt, pDeckFore.pt, _strokePaint);
    }

    // 4. Contour de coque (mise en avant du joueur local / alerte abandon)
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pForeL.pt.dx, pForeL.pt.dy)
      ..lineTo(pMidL.pt.dx, pMidL.pt.dy)
      ..lineTo(pAftL.pt.dx, pAftL.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pAftR.pt.dx, pAftR.pt.dy)
      ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
      ..lineTo(pForeR.pt.dx, pForeR.pt.dy)
      ..close();
    _strokePaint
      ..color = isAbandoned
          ? const Color(0xFFFCA5A5)
          : (isBlinking
              ? const Color(0xFFEF4444)
              : (isMe
                  ? const Color(0xFF00E5FF).withOpacity(0.9 * opacity)
                  : Colors.white.withOpacity(0.38 * opacity)))
      ..strokeWidth = (isMe || isAbandoned || isBlinking) ? 1.6 : 0.9;
    canvas.drawPath(_path, _strokePaint);

    // 5. Cockpit creusé (intérieur sombre + hiloire)
    final cFore = project(Vec3(x + 0.58, 0.34 + bob, z));
    final cAft = project(Vec3(x - 0.52, 0.33 + bob, z));
    final cL = project(Vec3(x + 0.02, 0.34 + bob, z - 0.21));
    final cR = project(Vec3(x + 0.02, 0.34 + bob, z + 0.21));
    if (cFore != null && cAft != null && cL != null && cR != null) {
      _path
        ..reset()
        ..moveTo(cFore.pt.dx, cFore.pt.dy)
        ..quadraticBezierTo(cL.pt.dx, cL.pt.dy, cAft.pt.dx, cAft.pt.dy)
        ..quadraticBezierTo(cR.pt.dx, cR.pt.dy, cFore.pt.dx, cFore.pt.dy)
        ..close();
      _fillPaint.color = const Color(0xFF0B131E).withOpacity(0.92 * opacity);
      canvas.drawPath(_path, _fillPaint);
      if (detailed) {
        _strokePaint
          ..color = Color.lerp(baseHull, Colors.white, 0.35)!.withOpacity(0.65 * opacity)
          ..strokeWidth = (cFore.scale * 0.045).clamp(0.8, 1.8);
        canvas.drawPath(_path, _strokePaint);
      }
    }

    return pDeckMid.pt;
  }

  Offset _drawPaddlerAndPaddle(
    Canvas canvas, {
    required double x,
    required double z,
    required double bob,
    required double strokePhase,
    double driveSurge = 0.0,
    required bool isMe,
    required bool isAbandoned,
    required double opacity,
    required KayakCustomization kayak,
    required double depth,
    required bool detailed,
    required Offset fallbackAnchor,
  }) {
    final s = isAbandoned ? 0.0 : math.sin(strokePhase);
    final c = isAbandoned ? 0.0 : math.cos(strokePhase);

    // Cinématique du buste : inclinaison avant accentuée au drive + rotation d'épaules
    final torsoTwistZ = s * 0.08;
    final torsoLeanX = 0.06 + s.abs() * 0.08 + (isAbandoned ? 0.0 : driveSurge * 0.05);

    final pSeat = project(Vec3(x - 0.04, 0.36 + bob, z));
    final pChest = project(Vec3(x + torsoLeanX, 0.78 + bob, z + torsoTwistZ * 0.4));
    final pShL = project(Vec3(x + torsoLeanX - s * 0.08, 0.86 + bob, z - 0.21));
    final pShR = project(Vec3(x + torsoLeanX + s * 0.08, 0.86 + bob, z + 0.21));
    final pHead = project(Vec3(x + torsoLeanX * 1.15, 1.12 + bob, z + torsoTwistZ * 0.25));

    if (pSeat == null || pHead == null) return fallbackAnchor;

    final jerseyBase = isAbandoned
        ? const Color(0xFFFCA5A5)
        : (isMe ? const Color(0xFF00D4FF) : const Color(0xFFE2E8F0));
    final jerseyLit = theme
        .applyFog(theme.faceShade(jerseyBase, const Vec3(0.3, 0.8, -0.4), 1.05), depth)
        .withOpacity(opacity);
    final jerseyShade = theme
        .applyFog(theme.faceShade(jerseyBase, const Vec3(-0.4, 0.4, 0.6), 0.84), depth)
        .withOpacity(opacity);
    final skinCol = theme
        .applyFog(theme.faceShade(const Color(0xFFE8BE9E), const Vec3(0.3, 0.8, 0.2)), depth)
        .withOpacity(opacity);
    final bladeCol = theme
        .applyFog(isAbandoned ? const Color(0xFFEF4444) : kayak.bladeColor, depth)
        .withOpacity(opacity);

    // 1. Buste proportionné (polygone trapézoïdal athlétique en LOD 0, segment épais en LOD 1)
    if (detailed && pShL != null && pShR != null && pChest != null) {
      final hipW = (pSeat.scale * 0.14).clamp(2.2, 8.0);
      _path
        ..reset()
        ..moveTo(pSeat.pt.dx - hipW, pSeat.pt.dy)
        ..lineTo(pShL.pt.dx, pShL.pt.dy)
        ..lineTo(pShR.pt.dx, pShR.pt.dy)
        ..lineTo(pSeat.pt.dx + hipW, pSeat.pt.dy)
        ..close();
      _fillPaint.color = jerseyLit;
      canvas.drawPath(_path, _fillPaint);

      // Ombre latérale du gilet / maillot pour donner du volume
      _path
        ..reset()
        ..moveTo(pSeat.pt.dx, pSeat.pt.dy)
        ..lineTo(pChest.pt.dx, pShR.pt.dy)
        ..lineTo(pShR.pt.dx, pShR.pt.dy)
        ..lineTo(pSeat.pt.dx + hipW, pSeat.pt.dy)
        ..close();
      _fillPaint.color = jerseyShade;
      canvas.drawPath(_path, _fillPaint);

      // Liseré dorsal / gilet de sauvetage racing
      _strokePaint
        ..color = (isMe ? Colors.white : bladeCol).withOpacity(0.55 * opacity)
        ..strokeWidth = (pChest.scale * 0.05).clamp(0.8, 2.0);
      canvas.drawLine(pSeat.pt, pChest.pt, _strokePaint);
    } else {
      final torsoW = (pSeat.scale * 0.24).clamp(2.6, 12.0);
      _strokePaint
        ..color = jerseyLit
        ..strokeWidth = torsoW
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pSeat.pt, pChest?.pt ?? pHead.pt, _strokePaint);
    }

    // 2. Tête + casquette / visière sport
    final headR = (pHead.scale * 0.135).clamp(2.2, 8.5);
    _fillPaint.color = skinCol;
    canvas.drawCircle(pHead.pt, headR, _fillPaint);

    // Casquette / casque coloré sur le haut de la tête
    _fillPaint.color = bladeCol;
    canvas.drawArc(
      Rect.fromCircle(center: pHead.pt, radius: headR * 1.06),
      math.pi * 1.05,
      math.pi * 0.9,
      true,
      _fillPaint,
    );

    // 3. Pagaie double 3D + bras articulés (épaule -> coude -> main)
    // En kayak : quand la pale droite (Z+) plonge dans l'eau (s > 0), la pale gauche (Z-) monte.
    final tipXRight = x + 0.35 + c * 0.42;
    final tipYRight = (0.58 - s * 0.56).clamp(0.02, 1.35) + bob;
    final tipZRight = z + 1.05;

    final tipXLeft = x + 0.35 - c * 0.42;
    final tipYLeft = (0.58 + s * 0.56).clamp(0.02, 1.35) + bob;
    final tipZLeft = z - 1.05;

    final pTipL = project(Vec3(tipXLeft, tipYLeft, tipZLeft));
    final pTipR = project(Vec3(tipXRight, tipYRight, tipZRight));

    if (pTipL != null && pTipR != null) {
      // Bras articulés en LOD 0 (les mains tiennent le manche à ~32% du centre)
      if (detailed && pShL != null && pShR != null) {
        final handL = Offset.lerp(pTipL.pt, pTipR.pt, 0.32)!;
        final handR = Offset.lerp(pTipL.pt, pTipR.pt, 0.68)!;
        final armW = (pHead.scale * 0.085).clamp(1.4, 4.4);
        final elbowDrop = (pHead.scale * 0.10).clamp(1.5, 5.5);

        final elbowL = Offset(
          (pShL.pt.dx + handL.dx) * 0.5 - elbowDrop * 0.35,
          (pShL.pt.dy + handL.dy) * 0.5 + elbowDrop,
        );
        final elbowR = Offset(
          (pShR.pt.dx + handR.dx) * 0.5 + elbowDrop * 0.35,
          (pShR.pt.dy + handR.dy) * 0.5 + elbowDrop,
        );

        _strokePaint
          ..color = jerseyShade
          ..strokeWidth = armW
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        // Bras gauche
        canvas.drawLine(pShL.pt, elbowL, _strokePaint);
        _strokePaint.color = skinCol;
        canvas.drawLine(elbowL, handL, _strokePaint);

        // Bras droit
        _strokePaint.color = jerseyLit;
        canvas.drawLine(pShR.pt, elbowR, _strokePaint);
        _strokePaint.color = skinCol;
        canvas.drawLine(elbowR, handR, _strokePaint);
      }

      // Manche carbone fin
      final shaftCol = theme.isNight
          ? Colors.white.withOpacity(0.75 * opacity)
          : const Color(0xFF1E293B).withOpacity(0.88 * opacity);
      _strokePaint
        ..color = shaftCol
        ..strokeWidth = (pHead.scale * 0.045).clamp(1.0, 2.6)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pTipL.pt, pTipR.pt, _strokePaint);

      // Pales profilées (forme goutte d'eau orientée dans l'axe du manche)
      final dx = pTipR.pt.dx - pTipL.pt.dx;
      final dy = pTipR.pt.dy - pTipL.pt.dy;
      final shaftLen = math.sqrt(dx * dx + dy * dy);
      if (shaftLen > 2.0) {
        final ux = dx / shaftLen;
        final uy = dy / shaftLen;
        final bladeLen = (pHead.scale * 0.34).clamp(4.0, 16.0);
        final bladeW = (bladeLen * 0.42).clamp(1.8, 6.5);

        _drawProfiledBlade(
          canvas,
          tip: pTipL.pt,
          dirX: -ux,
          dirY: -uy,
          length: bladeLen,
          width: bladeW,
          color: bladeCol,
          opacity: opacity,
          detailed: detailed,
        );
        _drawProfiledBlade(
          canvas,
          tip: pTipR.pt,
          dirX: ux,
          dirY: uy,
          length: bladeLen,
          width: bladeW,
          color: bladeCol,
          opacity: opacity,
          detailed: detailed,
        );
      }
    }

    return pHead.pt;
  }

  void _drawProfiledBlade(
    Canvas canvas, {
    required Offset tip,
    required double dirX,
    required double dirY,
    required double length,
    required double width,
    required Color color,
    required double opacity,
    required bool detailed,
  }) {
    final nx = -dirY;
    final ny = dirX;
    final end = Offset(tip.dx + dirX * length, tip.dy + dirY * length);
    final mid = Offset(tip.dx + dirX * length * 0.62, tip.dy + dirY * length * 0.62);
    final sideA = Offset(mid.dx + nx * width, mid.dy + ny * width);
    final sideB = Offset(mid.dx - nx * width, mid.dy - ny * width);

    _path
      ..reset()
      ..moveTo(tip.dx, tip.dy)
      ..quadraticBezierTo(sideA.dx, sideA.dy, end.dx, end.dy)
      ..quadraticBezierTo(sideB.dx, sideB.dy, tip.dx, tip.dy)
      ..close();
    _fillPaint.color = color;
    canvas.drawPath(_path, _fillPaint);

    if (detailed) {
      _strokePaint
        ..color = Colors.white.withOpacity(0.55 * opacity)
        ..strokeWidth = 0.8;
      canvas.drawPath(_path, _strokePaint);
    }
  }

  /// LOD 2 (> 95m) : silhouette ultra-nette et performante pour les concurrents lointains.
  Offset? _drawLod2Far(
    Canvas canvas, {
    required double x,
    required double z,
    required double bob,
    required double wakeEnergy,
    required bool isMe,
    required bool isAbandoned,
    required bool isBlinking,
    required double opacity,
    required KayakCustomization kayak,
    required double depth,
  }) {
    final pBow = project(Vec3(x + 2.6, 0.22 + bob, z));
    final pStern = project(Vec3(x - 2.4, 0.20 + bob, z));
    final pL = project(Vec3(x, 0.24 + bob, z - 0.36));
    final pR = project(Vec3(x, 0.24 + bob, z + 0.36));
    if (pBow == null || pStern == null || pL == null || pR == null) return null;

    final fogFade = (1.0 - ((depth - 90.0) / 170.0)).clamp(0.25, 1.0);

    // Sillage minimal
    if (!isAbandoned && wakeEnergy > 0.08) {
      final pWake = project(Vec3(x - 6.0 - wakeEnergy * 4.0, 0.02, z));
      if (pWake != null) {
        _strokePaint
          ..color = Colors.white.withOpacity(0.18 * wakeEnergy * opacity * fogFade)
          ..strokeWidth = (pStern.scale * 0.12).clamp(0.8, 2.0)
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(pStern.pt, pWake.pt, _strokePaint);
      }
    }

    // Coque effilée
    final hullCol = theme
        .applyFog(isAbandoned ? const Color(0xFFEF4444) : kayak.hullColor, depth)
        .withOpacity(opacity);
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pL.pt.dx, pL.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pR.pt.dx, pR.pt.dy)
      ..close();
    _fillPaint.color = hullCol;
    canvas.drawPath(_path, _fillPaint);

    if (isMe || isAbandoned || isBlinking) {
      _strokePaint
        ..color = isAbandoned || isBlinking
            ? const Color(0xFFEF4444)
            : const Color(0xFF00E5FF)
        ..strokeWidth = 1.2;
      canvas.drawPath(_path, _strokePaint);
    }

    // Point pagayeur net
    final pHead = project(Vec3(x, 0.95 + bob, z)) ?? pBow;
    _fillPaint.color = theme
        .applyFog(isAbandoned ? const Color(0xFFFCA5A5) : kayak.bladeColor, depth)
        .withOpacity(opacity);
    canvas.drawCircle(pHead.pt, (pHead.scale * 0.18).clamp(1.6, 4.2), _fillPaint);

    return pHead.pt;
  }
}
