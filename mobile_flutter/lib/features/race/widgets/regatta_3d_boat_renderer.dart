import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/regatta_preferences.dart';
import 'regatta_3d_scenery_renderer.dart';
import 'regatta_3d_ultra_pipeline.dart';

/// Attitude dynamique instantanée d'un kayak autour de son centre de flottaison.
class BoatAttitude3D {
  final double bobY;
  final double pitchRad;
  final double rollRad;

  const BoatAttitude3D({
    this.bobY = 0.0,
    this.pitchRad = 0.0,
    this.rollRad = 0.0,
  });
}

/// Cinématique de l'extrémité d'une pale par rapport au repère local du kayak.
class PaddleTipKinematics {
  final double tipXRight;
  final double tipYRight;
  final double tipZRight;
  final double tipXLeft;
  final double tipYLeft;
  final double tipZLeft;

  const PaddleTipKinematics({
    required this.tipXRight,
    required this.tipYRight,
    required this.tipZRight,
    required this.tipXLeft,
    required this.tipYLeft,
    required this.tipZLeft,
  });

  bool get rightSubmerged => tipYRight < 0.0;
  bool get leftSubmerged => tipYLeft < 0.0;
}

/// Calcule la position 3D des extrémités des deux pales en permettant une
/// pénétration franche sous la surface (`y < 0.0`) pendant la phase de traction.
PaddleTipKinematics computePaddleTips({
  required double strokePhase,
  required double bobY,
  required bool isAbandoned,
}) {
  final s = isAbandoned ? 0.0 : math.sin(strokePhase);
  final c = isAbandoned ? 0.0 : math.cos(strokePhase);

  // En kayak : quand la pale droite (Z+) attaque (s > 0), elle plonge sous y = 0.0
  // (~ -0.28 m) et glisse vers l'arrière (cos), tandis que la pale gauche monte.
  final tipXRight = 0.34 + c * 0.48;
  final tipYRight = (0.56 - s * 0.84).clamp(-0.30, 1.40) + bobY;
  const tipZRight = 1.08;

  final tipXLeft = 0.34 - c * 0.48;
  final tipYLeft = (0.56 + s * 0.84).clamp(-0.30, 1.40) + bobY;
  const tipZLeft = -1.08;

  return PaddleTipKinematics(
    tipXRight: tipXRight,
    tipYRight: tipYRight,
    tipZRight: tipZRight,
    tipXLeft: tipXLeft,
    tipYLeft: tipYLeft,
    tipZLeft: tipZLeft,
  );
}

/// Particule d'onde concentrique à la surface de l'eau (réutilisée par pool).
class WaterRippleParticle {
  bool active = false;
  double x = 0.0;
  double z = 0.0;
  double age = 0.0;
  double maxAge = 0.85;
  double startRadius = 0.14;
  double endRadius = 0.95;
  double strength = 1.0;

  void reset({
    required double x,
    required double z,
    required double maxAge,
    required double startRadius,
    required double endRadius,
    required double strength,
  }) {
    active = true;
    this.x = x;
    this.z = z;
    age = 0.0;
    this.maxAge = maxAge;
    this.startRadius = startRadius;
    this.endRadius = endRadius;
    this.strength = strength;
  }

  void step(double dt) {
    if (!active) return;
    age += dt;
    if (age >= maxAge) {
      active = false;
    }
  }
}

/// Particule légère d'éclaboussure de pale (réutilisée par pool).
class SplashDropParticle {
  bool active = false;
  double x = 0.0;
  double y = 0.0;
  double z = 0.0;
  double vx = 0.0;
  double vy = 0.0;
  double vz = 0.0;
  double age = 0.0;
  double maxAge = 0.42;
  double size = 0.06;

  void reset({
    required double x,
    required double y,
    required double z,
    required double vx,
    required double vy,
    required double vz,
    required double maxAge,
    required double size,
  }) {
    active = true;
    this.x = x;
    this.y = y;
    this.z = z;
    this.vx = vx;
    this.vy = vy;
    this.vz = vz;
    age = 0.0;
    this.maxAge = maxAge;
    this.size = size;
  }

  void step(double dt) {
    if (!active) return;
    age += dt;
    if (age >= maxAge) {
      active = false;
      return;
    }
    x += vx * dt;
    y += vy * dt;
    z += vz * dt;
    vy -= 5.8 * dt;
    if (y < 0.0) {
      y = 0.0;
      active = false;
    }
  }
}

/// Rendu 3D volumétrique des kayaks de course, pagayeurs articulés, pagaies
/// asymétriques profilées (avec immersion sous la ligne de flottaison),
/// sillages translucides, moustache d'étrave & effets d'impact poolés.
/// Optimisé 60 FPS (réutilisation des Paint/Path, zéro allocation par frame).
class Regatta3DBoatRenderer {
  final ProjectFn project;
  final LightingTheme3D theme;
  final Regatta3DQuality quality;
  final double elapsed;
  final bool perfThrottled;
  final double drsScale;
  final bool allowSecondaryFoam;

  final Paint _fillPaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke;
  final Path _path = Path();

  // Pivot et trigonométrie précalculés une fois par kayak avant son rendu
  double _boatX = 0.0;
  double _boatY = 0.22;
  double _boatZ = 0.0;
  double _cosP = 1.0;
  double _sinP = 0.0;
  double _cosR = 1.0;
  double _sinR = 0.0;

  Regatta3DBoatRenderer({
    required this.project,
    required this.theme,
    required this.quality,
    required this.elapsed,
    this.perfThrottled = false,
    this.drsScale = 1.0,
    this.allowSecondaryFoam = true,
  });

  void _setBoatTransform(double x, double z, BoatAttitude3D att) {
    _boatX = x;
    _boatY = 0.22 + att.bobY;
    _boatZ = z;
    _cosP = math.cos(att.pitchRad);
    _sinP = math.sin(att.pitchRad);
    _cosR = math.cos(att.rollRad);
    _sinR = math.sin(att.rollRad);
  }

  /// Transforme un point local du kayak (relatif au centre `(0, 0.22, 0)`) en monde.
  /// - `pitch > 0` soulève la proue (`+X`).
  /// - `roll > 0` incline légèrement la coque vers la droite (`+Z`).
  Vec3 _localToWorld(double lx, double ly, double lz) {
    final py = ly * _cosP + lx * _sinP;
    final px = lx * _cosP - ly * _sinP;
    final ry = py * _cosR - lz * _sinR;
    final rz = lz * _cosR + py * _sinR;
    return Vec3(_boatX + px, _boatY + ry, _boatZ + rz);
  }

  Proj3D? _projectLocal(double lx, double ly, double lz) {
    return project(_localToWorld(lx, ly, lz));
  }

  /// Dessine les ondes concentriques et gouttelettes actives issues des pools.
  void drawWaterEffects(
    Canvas canvas, {
    required List<WaterRippleParticle> ripples,
    required List<SplashDropParticle> droplets,
  }) {
    final allowDrops = !perfThrottled && quality != Regatta3DQuality.eco;

    // 1. Ondes concentriques d'écume à la surface de l'eau
    _strokePaint.strokeCap = StrokeCap.round;
    for (int i = 0; i < ripples.length; i++) {
      final r = ripples[i];
      if (!r.active) continue;
      final p = project(Vec3(r.x, 0.02, r.z));
      if (p == null || p.depth > 130.0) continue;
      final t = (r.age / r.maxAge).clamp(0.0, 1.0);
      final easeOut = 1.0 - (1.0 - t) * (1.0 - t);
      final radius = r.startRadius + (r.endRadius - r.startRadius) * easeOut;
      final fogFade = (1.0 - (p.depth / 130.0)).clamp(0.0, 1.0);
      final alpha = (1.0 - t) * 0.56 * r.strength * fogFade;
      if (alpha <= 0.02) continue;

      final rx = (p.scale * radius).clamp(2.5, 30.0);
      final ry = (rx * 0.34).clamp(1.2, 11.0);
      _strokePaint
        ..color = Colors.white.withOpacity(alpha)
        ..strokeWidth = (p.scale * 0.055 * (1.0 - t * 0.45)).clamp(0.7, 2.0);
      canvas.drawOval(
        Rect.fromCenter(center: p.pt, width: rx * 2.0, height: ry * 2.0),
        _strokePaint,
      );

      // Deuxième anneau interne très léger en mode non throttlé
      if (allowDrops && t > 0.14 && t < 0.88) {
        final innerRx = rx * 0.62;
        final innerRy = ry * 0.62;
        _strokePaint
          ..color = const Color(0xFFE0F7FA).withOpacity(alpha * 0.52)
          ..strokeWidth = (p.scale * 0.032).clamp(0.6, 1.3);
        canvas.drawOval(
          Rect.fromCenter(center: p.pt, width: innerRx * 2.0, height: innerRy * 2.0),
          _strokePaint,
        );
      }
    }

    // 2. Gouttelettes d'éclaboussure légères (coupées automatiquement si eco/throttlé)
    if (!allowDrops) return;
    for (int i = 0; i < droplets.length; i++) {
      final d = droplets[i];
      if (!d.active) continue;
      final p = project(Vec3(d.x, d.y, d.z));
      if (p == null || p.depth > 95.0) continue;
      final t = (d.age / d.maxAge).clamp(0.0, 1.0);
      final fogFade = (1.0 - (p.depth / 95.0)).clamp(0.0, 1.0);
      final alpha = (1.0 - t) * 0.72 * fogFade;
      if (alpha <= 0.03) continue;
      final rad = (p.scale * d.size * (1.0 - t * 0.25)).clamp(0.9, 3.6);
      _fillPaint.color = const Color(0xFFE8FBFF).withOpacity(alpha);
      canvas.drawCircle(p.pt, rad, _fillPaint);
    }
  }

  /// Dessine le kayak en 3D et retourne la position écran de la tête (pour le badge).
  Offset? drawKayak3D(
    Canvas canvas, {
    required double x,
    required double z,
    required double bob,
    BoatAttitude3D? attitude,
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
    final att = attitude ?? BoatAttitude3D(bobY: bob);
    _setBoatTransform(x, z, att);

    final effectiveQuality =
        perfThrottled && quality == Regatta3DQuality.ultra
            ? Regatta3DQuality.balanced
            : quality;
    final int lod = resolveManualLod3D(
      depthM: depth,
      quality: effectiveQuality,
      isPlayerBoat: isMe,
      drsScale: drsScale,
    );
    final speedRatio = isAbandoned ? 0.0 : (speedMs / 5.5).clamp(0.0, 1.0);
    final powerRatio = isAbandoned ? 0.0 : (watts / 320.0).clamp(0.0, 1.0);
    final wakeEnergy =
        (math.max(speedRatio, powerRatio * 0.85) + driveSurge * 0.28).clamp(0.0, 1.25);

    if (lod == 2) {
      return _drawLod2Far(
        canvas,
        x: x,
        z: z,
        bob: att.bobY,
        wakeEnergy: wakeEnergy,
        isMe: isMe,
        isAbandoned: isAbandoned,
        isBlinking: isBlinking,
        opacity: opacity,
        kayak: kayak,
        depth: depth,
      );
    }

    // 1. Sillage en V translucide + moustache d'étrave
    if (!isAbandoned) {
      _drawWakeAndBowWave(
        canvas,
        x: x,
        z: z,
        wakeEnergy: wakeEnergy,
        driveSurge: driveSurge,
        depth: depth,
        opacity: opacity,
        detailed: lod == 0,
      );
    }

    // 2. Ombre portée directionnelle + reflet translucide de la coque sur l'eau
    _drawWaterShadow(
      canvas,
      x: x,
      z: z,
      opacity: opacity,
      depth: depth,
      kayak: kayak,
      isAbandoned: isAbandoned,
      detailed: lod == 0,
    );

    // 3. Coque volumétrique 3D satinée (rocker, pont bombé, hiloire, siège, spéculaire)
    final deckCenter = _drawVolumetricHull(
      canvas,
      isMe: isMe,
      isAbandoned: isAbandoned,
      isBlinking: isBlinking,
      opacity: opacity,
      kayak: kayak,
      depth: depth,
      detailed: lod == 0,
    );
    if (deckCenter == null) return null;

    // 4. Pagayeur articulé & pagaie double asymétrique avec immersion réelle
    return _drawPaddlerAndPaddle(
      canvas,
      bobY: att.bobY,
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
    KayakCustomization? kayak,
    bool isAbandoned = false,
    bool detailed = false,
  }) {
    final pBow = project(Vec3(x + 2.75, 0.01, z));
    final pStern = project(Vec3(x - 2.55, 0.01, z));
    final pL = project(Vec3(x + 0.05, 0.01, z - 0.44));
    final pR = project(Vec3(x + 0.05, 0.01, z + 0.44));
    if (pBow == null || pStern == null || pL == null || pR == null) return;

    final fogFade = (1.0 - (depth / 150.0)).clamp(0.15, 1.0);
    final cascade = resolveUltraShadowCascade(
      depthM: depth,
      isUltraActive: quality == Regatta3DQuality.ultra && !perfThrottled,
      drsScale: drsScale,
    );
    final isUltraNear = cascade == UltraShadowCascade.near && detailed;

    if (isUltraNear) {
      // CSM Cascade 0 (proche <= 38 m) : ombre portée directionnelle précise + reflet ondulé de coque
      final sunY = math.max(0.32, theme.sunDir.y);
      final castScale = (0.38 / sunY).clamp(0.28, 1.15);
      final offX = -theme.sunDir.x * castScale;
      final offZ = -theme.sunDir.z * castScale;

      final sBow = project(Vec3(x + 2.85 + offX, 0.008, z + offZ));
      final sStern = project(Vec3(x - 2.65 + offX, 0.008, z + offZ));
      final sL = project(Vec3(x + 0.05 + offX, 0.008, z - 0.56 + offZ));
      final sR = project(Vec3(x + 0.05 + offX, 0.008, z + 0.56 + offZ));
      if (sBow != null && sStern != null && sL != null && sR != null) {
        _path
          ..reset()
          ..moveTo(sBow.pt.dx, sBow.pt.dy)
          ..lineTo(sL.pt.dx, sL.pt.dy)
          ..lineTo(sStern.pt.dx, sStern.pt.dy)
          ..lineTo(sR.pt.dx, sR.pt.dy)
          ..close();
        _fillPaint.color = const Color(0xFF010812)
            .withOpacity((theme.isNight ? 0.22 : 0.28) * opacity * fogFade);
        canvas.drawPath(_path, _fillPaint);
      }

      // 2. Reflet translucide ondulé de la coque dans l'eau (teinte réelle du kayak)
      if (kayak != null && !isAbandoned) {
        final reflHull = Color.lerp(
          kayak.hullColor,
          theme.waterShallow,
          theme.isNight ? 0.58 : 0.36,
        )!;
        final reflSlices = allowSecondaryFoam ? 3 : 2;
        for (int s = 0; s < reflSlices; s++) {
          final frac = (s + 1) / reflSlices;
          final rippleZ = math.sin(elapsed * 4.4 + x * 0.45 + s * 1.9) * (0.05 + frac * 0.08);
          final yDrop = -0.14 * frac;
          final rBow = project(Vec3(x + 2.35 - frac * 0.25, yDrop, z + rippleZ));
          final rStern = project(Vec3(x - 2.20 + frac * 0.25, yDrop, z + rippleZ));
          final rL = project(Vec3(x + 0.05, yDrop, z - (0.38 + frac * 0.14) + rippleZ));
          final rR = project(Vec3(x + 0.05, yDrop, z + (0.38 + frac * 0.14) + rippleZ));
          if (rBow == null || rStern == null || rL == null || rR == null) continue;

          _path
            ..reset()
            ..moveTo(rBow.pt.dx, rBow.pt.dy)
            ..lineTo(rL.pt.dx, rL.pt.dy)
            ..lineTo(rStern.pt.dx, rStern.pt.dy)
            ..lineTo(rR.pt.dx, rR.pt.dy)
            ..close();
          final reflAlpha = ((theme.isNight ? 0.16 : 0.24) * (1.0 - frac * 0.52) * opacity * fogFade)
              .clamp(0.02, 0.26);
          _fillPaint.color = reflHull.withOpacity(reflAlpha);
          canvas.drawPath(_path, _fillPaint);
        }
      }
    } else if (cascade == UltraShadowCascade.mid) {
      // CSM Cascade 1 (intermédiaire 38..95 m) : ombre projetée douce légère (coût minimal)
      final sunY = math.max(0.32, theme.sunDir.y);
      final castScale = (0.32 / sunY).clamp(0.24, 0.90);
      final midShadow = project(
        Vec3(x - theme.sunDir.x * castScale, 0.008, z - theme.sunDir.z * castScale),
      );
      if (midShadow != null) {
        _fillPaint.color = const Color(0xFF010812)
            .withOpacity((theme.isNight ? 0.16 : 0.20) * opacity * fogFade);
        canvas.drawOval(
          Rect.fromCenter(
            center: midShadow.pt,
            width: (midShadow.scale * 4.4).clamp(6.0, 46.0),
            height: (midShadow.scale * 0.9).clamp(2.0, 12.0),
          ),
          _fillPaint,
        );
      }
    }

    // 3. Occlusion ambiante de contact (cœur sombre directement sous la quille)
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pL.pt.dx, pL.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pR.pt.dx, pR.pt.dy)
      ..close();
    _fillPaint.color = const Color(0xFF020B14)
        .withOpacity((isUltraNear ? 0.44 : 0.34) * opacity * fogFade);
    canvas.drawPath(_path, _fillPaint);
  }

  void _drawWakeAndBowWave(
    Canvas canvas, {
    required double x,
    required double z,
    required double wakeEnergy,
    double driveSurge = 0.0,
    required double depth,
    required double opacity,
    required bool detailed,
  }) {
    if (wakeEnergy < 0.03) return;
    final fogFade = (1.0 - (depth / 165.0)).clamp(0.0, 1.0);
    if (fogFade <= 0.04) return;

    final wakeLen = 5.4 + wakeEnergy * 9.8 + driveSurge * 2.4;
    final wakeHalfW = 0.94 + wakeEnergy * 1.72 + driveSurge * 0.36;
    final stern = project(Vec3(x - 2.42, 0.02, z));
    final wakeL = project(Vec3(x - 2.42 - wakeLen, 0.01, z - wakeHalfW));
    final wakeR = project(Vec3(x - 2.42 - wakeLen, 0.01, z + wakeHalfW));
    if (stern == null || wakeL == null || wakeR == null) return;

    // Cône translucide intérieur du sillage en V
    if (detailed) {
      final innerL = project(Vec3(x - 2.42 - wakeLen * 0.78, 0.015, z - wakeHalfW * 0.56));
      final innerR = project(Vec3(x - 2.42 - wakeLen * 0.78, 0.015, z + wakeHalfW * 0.56));
      if (innerL != null && innerR != null) {
        _path
          ..reset()
          ..moveTo(stern.pt.dx, stern.pt.dy)
          ..lineTo(wakeL.pt.dx, wakeL.pt.dy)
          ..lineTo(wakeR.pt.dx, wakeR.pt.dy)
          ..close();
        // En mode Ultra : lueur aquatique translucide sous-marine dans le sillage
        final wakeOuterCol = (quality == Regatta3DQuality.ultra && !perfThrottled)
            ? Color.lerp(theme.waterShallow, const Color(0xFFB2F7FF), 0.55)!
            : const Color(0xFFE0F7FA);
        _fillPaint.color = wakeOuterCol
            .withOpacity((0.08 + wakeEnergy * 0.16) * opacity * fogFade);
        canvas.drawPath(_path, _fillPaint);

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

      // Chevrons d'écume animés dans le sillage (réduits si perfThrottled)
      final chevronCount = perfThrottled
          ? 2
          : (quality == Regatta3DQuality.ultra ? 5 : 3);
      _strokePaint
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      for (int i = 0; i < chevronCount; i++) {
        final phase = ((elapsed * (1.4 + wakeEnergy * 1.6) + i / chevronCount) % 1.0);
        final distBack = 2.65 + phase * (wakeLen * 0.86);
        final halfSpan = 0.26 + phase * (wakeHalfW * 0.85);
        final pC = project(Vec3(x - distBack + 0.55, 0.02, z));
        final pCL = project(Vec3(x - distBack, 0.02, z - halfSpan));
        final pCR = project(Vec3(x - distBack, 0.02, z + halfSpan));
        if (pC != null && pCL != null && pCR != null) {
          final alpha = (1.0 - phase) * (0.14 + wakeEnergy * 0.24) * opacity * fogFade;
          _strokePaint
            ..color = Colors.white.withOpacity(alpha)
            ..strokeWidth = (pC.scale * 0.085).clamp(0.8, 2.3);
          _path
            ..reset()
            ..moveTo(pCL.pt.dx, pCL.pt.dy)
            ..lineTo(pC.pt.dx, pC.pt.dy)
            ..lineTo(pCR.pt.dx, pCR.pt.dy);
          canvas.drawPath(_path, _strokePaint);
        }
      }

      // Fine moustache d'étrave (bow wave V) proportionnelle à la vitesse
      if (wakeEnergy > 0.16 && !perfThrottled) {
        final bowCut = project(Vec3(x + 2.48, 0.02, z));
        final bowSpan = 0.42 + wakeEnergy * 0.48;
        final bowBack = 1.15 + wakeEnergy * 0.95;
        final bowL = project(Vec3(x + 2.48 - bowBack, 0.015, z - bowSpan));
        final bowR = project(Vec3(x + 2.48 - bowBack, 0.015, z + bowSpan));
        if (bowCut != null && bowL != null && bowR != null) {
          _strokePaint
            ..color = Colors.white.withOpacity((0.18 + wakeEnergy * 0.30) * opacity * fogFade)
            ..strokeWidth = (bowCut.scale * 0.065).clamp(0.8, 2.0)
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(bowCut.pt, bowL.pt, _strokePaint);
          canvas.drawLine(bowCut.pt, bowR.pt, _strokePaint);
        }
      }

      // Mode ULTRA uniquement : mousse dynamique (foam) le long de la ligne de flottaison
      // et rubans d'écume dans les 4 premiers mètres du sillage (overdraw strictement borné).
      if (quality == Regatta3DQuality.ultra &&
          !perfThrottled &&
          allowSecondaryFoam &&
          wakeEnergy > 0.10) {
        final foamPulse = 0.82 + 0.18 * math.sin(elapsed * 7.5 + x * 0.9);
        final foamAlpha =
            ((0.24 + wakeEnergy * 0.32) * foamPulse * opacity * fogFade)
                .clamp(0.0, 0.62);
        final cBow = project(Vec3(x + 2.52, 0.025, z));
        final cMidL = project(Vec3(x + 0.45, 0.025, z - (0.39 + wakeEnergy * 0.08)));
        final cMidR = project(Vec3(x + 0.45, 0.025, z + (0.39 + wakeEnergy * 0.08)));
        final cAftL = project(Vec3(x - 1.75, 0.02, z - (0.30 + wakeEnergy * 0.12)));
        final cAftR = project(Vec3(x - 1.75, 0.02, z + (0.30 + wakeEnergy * 0.12)));
        if (cBow != null && cMidL != null && cMidR != null && cAftL != null && cAftR != null) {
          _strokePaint
            ..color = const Color(0xFFF2FDFF).withOpacity(foamAlpha)
            ..strokeWidth = (cBow.scale * 0.062).clamp(1.0, 2.4)
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round;
          _path
            ..reset()
            ..moveTo(cAftL.pt.dx, cAftL.pt.dy)
            ..quadraticBezierTo(cMidL.pt.dx, cMidL.pt.dy, cBow.pt.dx, cBow.pt.dy)
            ..quadraticBezierTo(cMidR.pt.dx, cMidR.pt.dy, cAftR.pt.dx, cAftR.pt.dy);
          canvas.drawPath(_path, _strokePaint);
        }

        // Deux traînées de mousse fine dans les 4 premiers mètres derrière la poupe
        for (int f = 0; f < 2; f++) {
          final sign = f == 0 ? -1.0 : 1.0;
          final wobble = math.sin(elapsed * 6.2 + f * 2.1 + x * 0.6) * 0.06;
          final fStart = project(Vec3(x - 2.35, 0.02, z + sign * 0.16));
          final fEnd = project(
            Vec3(x - (4.8 + wakeEnergy * 2.4), 0.015, z + sign * (0.48 + wakeEnergy * 0.25) + wobble),
          );
          if (fStart != null && fEnd != null) {
            _strokePaint
              ..color = Colors.white.withOpacity(foamAlpha * 0.72)
              ..strokeWidth = (fStart.scale * 0.048).clamp(0.8, 1.8);
            canvas.drawLine(fStart.pt, fEnd.pt, _strokePaint);
          }
        }
      }
    }

    // Lignes d'écume latérales du V
    _strokePaint
      ..color = Colors.white.withOpacity((0.15 + wakeEnergy * 0.34) * opacity * fogFade)
      ..strokeWidth = (stern.scale * 0.12).clamp(1.0, 3.4)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(stern.pt, wakeL.pt, _strokePaint);
    canvas.drawLine(stern.pt, wakeR.pt, _strokePaint);
  }

  Offset? _drawVolumetricHull(
    Canvas canvas, {
    required bool isMe,
    required bool isAbandoned,
    required bool isBlinking,
    required double opacity,
    required KayakCustomization kayak,
    required double depth,
    required bool detailed,
  }) {
    // Coordonnées locales autour du centre de flottaison (0, 0.22, 0).
    // Proue et poupe effilées avec léger rocker relevé pour une silhouette racing.
    final pBow = _projectLocal(2.86, 0.09, 0.0);
    final pStern = _projectLocal(-2.66, 0.05, 0.0);
    final pBowKeel = _projectLocal(2.44, -0.17, 0.0);
    final pSternKeel = _projectLocal(-2.30, -0.17, 0.0);

    final pFore2L = _projectLocal(2.02, 0.05, -0.14);
    final pFore2R = _projectLocal(2.02, 0.05, 0.14);
    final pFore1L = _projectLocal(1.12, 0.04, -0.27);
    final pFore1R = _projectLocal(1.12, 0.04, 0.27);
    final pMidL = _projectLocal(0.05, 0.04, -0.36);
    final pMidR = _projectLocal(0.05, 0.04, 0.36);
    final pAft1L = _projectLocal(-1.12, 0.03, -0.26);
    final pAft1R = _projectLocal(-1.12, 0.03, 0.26);
    final pAft2L = _projectLocal(-1.94, 0.03, -0.13);
    final pAft2R = _projectLocal(-1.94, 0.03, 0.13);

    final pForeKeelL = _projectLocal(1.12, -0.18, -0.16);
    final pForeKeelR = _projectLocal(1.12, -0.18, 0.16);
    final pMidKeelL = _projectLocal(0.05, -0.19, -0.23);
    final pMidKeelR = _projectLocal(0.05, -0.19, 0.23);
    final pAftKeelL = _projectLocal(-1.12, -0.18, -0.15);
    final pAftKeelR = _projectLocal(-1.12, -0.18, 0.15);

    final pDeckFore2 = _projectLocal(1.92, 0.11, 0.0);
    final pDeckFore1 = _projectLocal(1.08, 0.14, 0.0);
    final pDeckMid = _projectLocal(0.05, 0.16, 0.0);
    final pDeckAft1 = _projectLocal(-1.10, 0.11, 0.0);
    final pDeckAft2 = _projectLocal(-1.90, 0.08, 0.0);

    if (pBow == null ||
        pStern == null ||
        pFore2L == null ||
        pFore2R == null ||
        pFore1L == null ||
        pFore1R == null ||
        pMidL == null ||
        pMidR == null ||
        pAft1L == null ||
        pAft1R == null ||
        pAft2L == null ||
        pAft2R == null ||
        pDeckMid == null) {
      return null;
    }

    final baseHull = isAbandoned ? const Color(0xFFEF4444) : kayak.hullColor;
    final accentCol = isAbandoned ? const Color(0xFFFCA5A5) : kayak.glowColor;
    final specTint = Color.lerp(Colors.white, theme.sunColor, 0.35)!;

    // Couleurs ombragées : PBR Mobile (Cook-Torrance + Baked AO + Height Fog) en ULTRA,
    // ombrage directionnel léger standard en ECO / BALANCED.
    final useUltraPbr =
        quality == Regatta3DQuality.ultra && !perfThrottled && detailed;
    Color shadeHull(Vec3 normal, double boost, double bakedAo) {
      final lit = useUltraPbr
          ? MobilePbrBrdf.shadeSurface(
              albedo: baseHull,
              normal: normal,
              viewDir: const Vec3(-0.78, 0.42, 0.22),
              theme: theme,
              roughness: 0.28,
              metallic: 0.14,
              bakedAo: bakedAo,
            )
          : theme.faceShade(baseHull, normal, boost);
      final fogged = useUltraPbr
          ? applyExponentialHeightFog(
              baseColor: lit,
              fogColor: theme.fogColor,
              depthM: depth,
              heightY: 0.25,
              isNight: theme.isNight,
              maxFog: theme.fogMax,
            )
          : theme.applyFog(lit, depth);
      return fogged.withOpacity(opacity);
    }

    final leftFlankCol = shadeHull(const Vec3(0.0, -0.12, -1.0), 0.96, 0.86);
    final rightFlankCol = shadeHull(const Vec3(0.0, -0.12, 1.0), 0.96, 0.86);
    final deckTopCol = shadeHull(const Vec3(0.08, 1.0, -0.18), 1.10, 1.00);
    final deckShadowCol = shadeHull(const Vec3(-0.14, 0.78, 0.38), 0.86, 0.76);

    // 1. Flancs profilés (gauche Z- et droit Z+)
    if (pBowKeel != null &&
        pSternKeel != null &&
        pForeKeelL != null &&
        pForeKeelR != null &&
        pMidKeelL != null &&
        pMidKeelR != null &&
        pAftKeelL != null &&
        pAftKeelR != null) {
      _path
        ..reset()
        ..moveTo(pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pFore2L.pt.dx, pFore2L.pt.dy)
        ..lineTo(pFore1L.pt.dx, pFore1L.pt.dy)
        ..lineTo(pMidL.pt.dx, pMidL.pt.dy)
        ..lineTo(pAft1L.pt.dx, pAft1L.pt.dy)
        ..lineTo(pAft2L.pt.dx, pAft2L.pt.dy)
        ..lineTo(pStern.pt.dx, pStern.pt.dy)
        ..lineTo(pSternKeel.pt.dx, pSternKeel.pt.dy)
        ..lineTo(pAftKeelL.pt.dx, pAftKeelL.pt.dy)
        ..lineTo(pMidKeelL.pt.dx, pMidKeelL.pt.dy)
        ..lineTo(pForeKeelL.pt.dx, pForeKeelL.pt.dy)
        ..lineTo(pBowKeel.pt.dx, pBowKeel.pt.dy)
        ..close();
      if (detailed) {
        _fillPaint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(leftFlankCol, specTint, 0.16)!.withOpacity(opacity),
            leftFlankCol,
          ],
        ).createShader(Rect.fromPoints(pMidL.pt, pMidKeelL.pt));
      } else {
        _fillPaint.shader = null;
        _fillPaint.color = leftFlankCol;
      }
      canvas.drawPath(_path, _fillPaint);

      _path
        ..reset()
        ..moveTo(pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pFore2R.pt.dx, pFore2R.pt.dy)
        ..lineTo(pFore1R.pt.dx, pFore1R.pt.dy)
        ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
        ..lineTo(pAft1R.pt.dx, pAft1R.pt.dy)
        ..lineTo(pAft2R.pt.dx, pAft2R.pt.dy)
        ..lineTo(pStern.pt.dx, pStern.pt.dy)
        ..lineTo(pSternKeel.pt.dx, pSternKeel.pt.dy)
        ..lineTo(pAftKeelR.pt.dx, pAftKeelR.pt.dy)
        ..lineTo(pMidKeelR.pt.dx, pMidKeelR.pt.dy)
        ..lineTo(pForeKeelR.pt.dx, pForeKeelR.pt.dy)
        ..lineTo(pBowKeel.pt.dx, pBowKeel.pt.dy)
        ..close();
      if (detailed) {
        _fillPaint.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(rightFlankCol, specTint, 0.10)!.withOpacity(opacity),
            rightFlankCol,
          ],
        ).createShader(Rect.fromPoints(pMidR.pt, pMidKeelR.pt));
      } else {
        _fillPaint.shader = null;
        _fillPaint.color = rightFlankCol;
      }
      canvas.drawPath(_path, _fillPaint);
      _fillPaint.shader = null;

      // Ligne de flottaison composite discrète
      if (detailed) {
        _strokePaint
          ..color = const Color(0xFF07131E).withOpacity(0.62 * opacity)
          ..strokeWidth = (pMidL.scale * 0.05).clamp(0.8, 2.0)
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(pBowKeel.pt, pForeKeelL.pt, _strokePaint);
        canvas.drawLine(pForeKeelL.pt, pMidKeelL.pt, _strokePaint);
        canvas.drawLine(pMidKeelL.pt, pAftKeelL.pt, _strokePaint);
        canvas.drawLine(pAftKeelL.pt, pSternKeel.pt, _strokePaint);
        canvas.drawLine(pBowKeel.pt, pForeKeelR.pt, _strokePaint);
        canvas.drawLine(pForeKeelR.pt, pMidKeelR.pt, _strokePaint);
        canvas.drawLine(pMidKeelR.pt, pAftKeelR.pt, _strokePaint);
        canvas.drawLine(pAftKeelR.pt, pSternKeel.pt, _strokePaint);
      }
    }

    // 2. Pontage supérieur effilé (polygone 12 sommets avec finition satinée/brillante)
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pFore2L.pt.dx, pFore2L.pt.dy)
      ..lineTo(pFore1L.pt.dx, pFore1L.pt.dy)
      ..lineTo(pMidL.pt.dx, pMidL.pt.dy)
      ..lineTo(pAft1L.pt.dx, pAft1L.pt.dy)
      ..lineTo(pAft2L.pt.dx, pAft2L.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pAft2R.pt.dx, pAft2R.pt.dy)
      ..lineTo(pAft1R.pt.dx, pAft1R.pt.dy)
      ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
      ..lineTo(pFore1R.pt.dx, pFore1R.pt.dy)
      ..lineTo(pFore2R.pt.dx, pFore2R.pt.dy)
      ..close();

    if (!isAbandoned && kayak.pattern == KayakPattern.gradient) {
      final gradCol = theme
          .applyFog(theme.faceShade(accentCol, const Vec3(0.05, 1.0, 0.0), 1.05), depth)
          .withOpacity(opacity);
      _fillPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [deckTopCol, Color.lerp(deckTopCol, specTint, 0.24)!, gradCol],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(Rect.fromPoints(pStern.pt, pBow.pt));
      canvas.drawPath(_path, _fillPaint);
      _fillPaint.shader = null;
    } else if (detailed) {
      // Reflet spéculaire satiné sur le composite de la coque
      final sheenCol = Color.lerp(deckTopCol, specTint, theme.isNight ? 0.16 : 0.30)!
          .withOpacity(opacity);
      _fillPaint.shader = LinearGradient(
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
        colors: [deckTopCol, sheenCol, deckTopCol],
        stops: const [0.0, 0.44, 1.0],
      ).createShader(Rect.fromPoints(pStern.pt, pBow.pt));
      canvas.drawPath(_path, _fillPaint);
      _fillPaint.shader = null;
    } else {
      _fillPaint.color = deckTopCol;
      canvas.drawPath(_path, _fillPaint);
    }

    // Demi-pontage ombragé (crée l'arête centrale bombée du pont)
    if (pDeckFore2 != null && pDeckFore1 != null && pDeckAft1 != null && pDeckAft2 != null) {
      _path
        ..reset()
        ..moveTo(pBow.pt.dx, pBow.pt.dy)
        ..lineTo(pDeckFore2.pt.dx, pDeckFore2.pt.dy)
        ..lineTo(pDeckFore1.pt.dx, pDeckFore1.pt.dy)
        ..lineTo(pDeckMid.pt.dx, pDeckMid.pt.dy)
        ..lineTo(pDeckAft1.pt.dx, pDeckAft1.pt.dy)
        ..lineTo(pDeckAft2.pt.dx, pDeckAft2.pt.dy)
        ..lineTo(pStern.pt.dx, pStern.pt.dy)
        ..lineTo(pAft2R.pt.dx, pAft2R.pt.dy)
        ..lineTo(pAft1R.pt.dx, pAft1R.pt.dy)
        ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
        ..lineTo(pFore1R.pt.dx, pFore1R.pt.dy)
        ..lineTo(pFore2R.pt.dx, pFore2R.pt.dy)
        ..close();
      _fillPaint.color = (!isAbandoned && kayak.pattern == KayakPattern.dualTone)
          ? theme
              .applyFog(theme.faceShade(accentCol, const Vec3(0.0, 0.85, 0.4), 0.96), depth)
              .withOpacity(opacity)
          : deckShadowCol;
      canvas.drawPath(_path, _fillPaint);
    }

    // 3. Lignes de structure / bande sportive racing + brillance spéculaire
    if (!isAbandoned &&
        (kayak.pattern == KayakPattern.racingStripe ||
            kayak.pattern == KayakPattern.dualTone)) {
      _strokePaint
        ..color = theme.applyFog(accentCol, depth).withOpacity(0.92 * opacity)
        ..strokeWidth = (pMidL.scale * 0.088).clamp(1.2, 4.0)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pBow.pt, pDeckMid.pt, _strokePaint);
      canvas.drawLine(pDeckMid.pt, pStern.pt, _strokePaint);
    }

    if (detailed && pDeckFore1 != null && pDeckFore2 != null && pDeckAft1 != null) {
      // Ligne de nervure composite sur pont avant / arrière
      _strokePaint
        ..color = Colors.white.withOpacity(0.24 * opacity)
        ..strokeWidth = (pDeckFore1.scale * 0.032).clamp(0.7, 1.4)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pFore1L.pt, pDeckFore1.pt, _strokePaint);
      canvas.drawLine(pFore1R.pt, pDeckFore1.pt, _strokePaint);
      canvas.drawLine(pAft1L.pt, pDeckAft1.pt, _strokePaint);
      canvas.drawLine(pAft1R.pt, pDeckAft1.pt, _strokePaint);

      // Reflet spéculaire net le long de l'arête de proue (capte la lumière du soleil)
      _strokePaint
        ..color = specTint.withOpacity((theme.isNight ? 0.34 : 0.62) * opacity)
        ..strokeWidth = (pDeckFore2.scale * 0.048).clamp(0.8, 2.0)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(pBow.pt, pDeckFore2.pt, _strokePaint);
      canvas.drawLine(pDeckFore2.pt, pDeckFore1.pt, _strokePaint);
    }

    // Laque ULTRA : long reflet qui suit le galbe du pont
    if (useUltraPbr && pDeckFore1 != null && pDeckAft1 != null) {
      final foreEdge = Offset.lerp(pFore1L.pt, pDeckFore1.pt, 0.42)!;
      final midEdge = Offset.lerp(pMidL.pt, pDeckMid.pt, 0.34)!;
      final aftEdge = Offset.lerp(pAft1L.pt, pDeckAft1.pt, 0.42)!;
      _strokePaint
        ..color = Colors.white
            .withOpacity((theme.isNight ? 0.20 : 0.42) * opacity)
        ..strokeWidth = (pMidL.scale * 0.055).clamp(0.9, 2.6)
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(
        Path()
          ..moveTo(foreEdge.dx, foreEdge.dy)
          ..quadraticBezierTo(midEdge.dx, midEdge.dy, aftEdge.dx, aftEdge.dy),
        _strokePaint,
      );
    }

    // 4. Contour de coque (mise en avant nette du joueur local / alerte abandon)
    _path
      ..reset()
      ..moveTo(pBow.pt.dx, pBow.pt.dy)
      ..lineTo(pFore2L.pt.dx, pFore2L.pt.dy)
      ..lineTo(pFore1L.pt.dx, pFore1L.pt.dy)
      ..lineTo(pMidL.pt.dx, pMidL.pt.dy)
      ..lineTo(pAft1L.pt.dx, pAft1L.pt.dy)
      ..lineTo(pAft2L.pt.dx, pAft2L.pt.dy)
      ..lineTo(pStern.pt.dx, pStern.pt.dy)
      ..lineTo(pAft2R.pt.dx, pAft2R.pt.dy)
      ..lineTo(pAft1R.pt.dx, pAft1R.pt.dy)
      ..lineTo(pMidR.pt.dx, pMidR.pt.dy)
      ..lineTo(pFore1R.pt.dx, pFore1R.pt.dy)
      ..lineTo(pFore2R.pt.dx, pFore2R.pt.dy)
      ..close();
    _strokePaint
      ..color = isAbandoned
          ? const Color(0xFFFCA5A5)
          : (isBlinking
              ? const Color(0xFFEF4444)
              : (isMe
                  ? const Color(0xFF00E5FF).withOpacity(0.92 * opacity)
                  : Colors.white.withOpacity(0.36 * opacity)))
      ..strokeWidth = (isMe || isAbandoned || isBlinking) ? 1.65 : 0.9;
    canvas.drawPath(_path, _strokePaint);

    // 5. Cockpit creusé détaillé (hiloire moulée en relief + cuvette sombre + siège/dosseret)
    final cFore = _projectLocal(0.60, 0.14, 0.0);
    final cAft = _projectLocal(-0.56, 0.13, 0.0);
    final cL = _projectLocal(0.02, 0.14, -0.22);
    final cR = _projectLocal(0.02, 0.14, 0.22);
    if (cFore != null && cAft != null && cL != null && cR != null) {
      // Cuvette intérieure sombre
      _path
        ..reset()
        ..moveTo(cFore.pt.dx, cFore.pt.dy)
        ..quadraticBezierTo(cL.pt.dx, cL.pt.dy, cAft.pt.dx, cAft.pt.dy)
        ..quadraticBezierTo(cR.pt.dx, cR.pt.dy, cFore.pt.dx, cFore.pt.dy)
        ..close();
      _fillPaint.color = const Color(0xFF09111B).withOpacity(0.95 * opacity);
      canvas.drawPath(_path, _fillPaint);

      if (detailed) {
        // Rebord extérieur de l'hiloire (coaming composite moulé)
        _strokePaint
          ..color = const Color(0xFF0F172A).withOpacity(0.75 * opacity)
          ..strokeWidth = (cFore.scale * 0.078).clamp(1.4, 3.0);
        canvas.drawPath(_path, _strokePaint);

        _strokePaint
          ..color = Color.lerp(baseHull, specTint, 0.42)!.withOpacity(0.78 * opacity)
          ..strokeWidth = (cFore.scale * 0.036).clamp(0.8, 1.5);
        canvas.drawPath(_path, _strokePaint);

        // Siège / dosseret discret derrière le pagayeur
        final pSeatBackL = _projectLocal(-0.34, 0.17, -0.11);
        final pSeatBackR = _projectLocal(-0.34, 0.17, 0.11);
        if (pSeatBackL != null && pSeatBackR != null) {
          _strokePaint
            ..color = const Color(0xFF334155).withOpacity(0.92 * opacity)
            ..strokeWidth = (cFore.scale * 0.068).clamp(1.2, 2.8)
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(pSeatBackL.pt, pSeatBackR.pt, _strokePaint);
        }
      }
    }

    return pDeckMid.pt;
  }

  Offset _drawPaddlerAndPaddle(
    Canvas canvas, {
    required double bobY,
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

    // Cinématique du buste : inclinaison avant accentuée au drive + rotation d'épaules
    final torsoTwistZ = s * 0.085;
    final torsoLeanX = 0.06 + s.abs() * 0.085 + (isAbandoned ? 0.0 : driveSurge * 0.05);

    final pSeat = _projectLocal(-0.04, 0.14, 0.0);
    final pChest = _projectLocal(torsoLeanX, 0.56, torsoTwistZ * 0.4);
    final pShL = _projectLocal(torsoLeanX - s * 0.085, 0.64, -0.21);
    final pShR = _projectLocal(torsoLeanX + s * 0.085, 0.64, 0.21);
    final pHead = _projectLocal(torsoLeanX * 1.15, 0.90, torsoTwistZ * 0.25);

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

    // 1. Buste proportionné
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

      _path
        ..reset()
        ..moveTo(pSeat.pt.dx, pSeat.pt.dy)
        ..lineTo(pChest.pt.dx, pShR.pt.dy)
        ..lineTo(pShR.pt.dx, pShR.pt.dy)
        ..lineTo(pSeat.pt.dx + hipW, pSeat.pt.dy)
        ..close();
      _fillPaint.color = jerseyShade;
      canvas.drawPath(_path, _fillPaint);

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
    final ultraPaddler =
        quality == Regatta3DQuality.ultra && !perfThrottled && detailed;

    // ULTRA : gilet d'aide à la flottaison, bande réfléchissante, épaules et cou
    if (ultraPaddler && pShL != null && pShR != null) {
      final waistW = (pSeat.scale * 0.11).clamp(1.8, 6.5);
      final vestTopL = Offset.lerp(pShL.pt, pShR.pt, 0.16)!;
      final vestTopR = Offset.lerp(pShL.pt, pShR.pt, 0.84)!;
      final waistL = pSeat.pt.translate(-waistW, -waistW * 0.35);
      final waistR = pSeat.pt.translate(waistW, -waistW * 0.35);
      _path
        ..reset()
        ..moveTo(vestTopL.dx, vestTopL.dy)
        ..lineTo(vestTopR.dx, vestTopR.dy)
        ..lineTo(waistR.dx, waistR.dy)
        ..lineTo(waistL.dx, waistL.dy)
        ..close();
      _fillPaint.color =
          Color.lerp(bladeCol, Colors.black, 0.34)!.withOpacity(opacity);
      canvas.drawPath(_path, _fillPaint);

      _strokePaint
        ..color = Colors.white.withOpacity(0.78 * opacity)
        ..strokeWidth = (pHead.scale * 0.030).clamp(0.7, 1.8)
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset.lerp(vestTopL, waistL, 0.62)!,
        Offset.lerp(vestTopR, waistR, 0.62)!,
        _strokePaint,
      );

      _fillPaint.color = jerseyLit;
      canvas.drawCircle(pShL.pt, headR * 0.46, _fillPaint);
      canvas.drawCircle(pShR.pt, headR * 0.46, _fillPaint);

      _strokePaint
        ..color = skinCol
        ..strokeWidth = headR * 0.72;
      canvas.drawLine(
        Offset.lerp(pShL.pt, pShR.pt, 0.5)!,
        pHead.pt,
        _strokePaint,
      );
    }

    _fillPaint.color = skinCol;
    if (ultraPaddler) {
      _fillPaint.shader = RadialGradient(
        center: const Alignment(-0.35, -0.35),
        colors: [
          Color.lerp(skinCol, Colors.white, 0.28)!.withOpacity(opacity),
          skinCol,
          Color.lerp(skinCol, Colors.black, 0.30)!.withOpacity(opacity),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: pHead.pt, radius: headR));
    }
    canvas.drawCircle(pHead.pt, headR, _fillPaint);
    _fillPaint.shader = null;

    _fillPaint.color = bladeCol;
    canvas.drawArc(
      Rect.fromCircle(center: pHead.pt, radius: headR * 1.06),
      math.pi * 1.05,
      math.pi * 0.9,
      true,
      _fillPaint,
    );

    // 3. Pagaie double ergonomique avec pénétration franche sous l'eau (y < 0.0)
    final tips = computePaddleTips(
      strokePhase: strokePhase,
      bobY: bobY,
      isAbandoned: isAbandoned,
    );
    final wTipL = _localToWorld(tips.tipXLeft, tips.tipYLeft - 0.22 - bobY, tips.tipZLeft);
    final wTipR = _localToWorld(tips.tipXRight, tips.tipYRight - 0.22 - bobY, tips.tipZRight);

    final pTipL = project(wTipL);
    final pTipR = project(wTipR);

    if (pTipL != null && pTipR != null) {
      final handL = Offset.lerp(pTipL.pt, pTipR.pt, 0.32)!;
      final handR = Offset.lerp(pTipL.pt, pTipR.pt, 0.68)!;

      // Bras articulés en LOD 0
      if (detailed && pShL != null && pShR != null) {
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
        canvas.drawLine(pShL.pt, elbowL, _strokePaint);
        _strokePaint.color = skinCol;
        canvas.drawLine(elbowL, handL, _strokePaint);

        _strokePaint.color = jerseyLit;
        canvas.drawLine(pShR.pt, elbowR, _strokePaint);
        _strokePaint.color = skinCol;
        canvas.drawLine(elbowR, handR, _strokePaint);
      }

      // Manche carbone fin (avec coupure visuelle à la ligne de flottaison si immergé)
      final shaftCol = theme.isNight
          ? Colors.white.withOpacity(0.78 * opacity)
          : const Color(0xFF1E293B).withOpacity(0.92 * opacity);
      final shaftW = (pHead.scale * 0.048).clamp(1.0, 2.8);

      final wCenter = Vec3(
        (wTipL.x + wTipR.x) * 0.5,
        (wTipL.y + wTipR.y) * 0.5,
        (wTipL.z + wTipR.z) * 0.5,
      );

      _drawShaftHalf(canvas, wCenter, wTipL, shaftCol, shaftW, opacity, detailed);
      _drawShaftHalf(canvas, wCenter, wTipR, shaftCol, shaftW, opacity, detailed);

      // Gaines / repères de prise de main sur le manche en LOD 0
      if (detailed) {
        _strokePaint
          ..color = Color.lerp(bladeCol, Colors.white, 0.28)!.withOpacity(0.85 * opacity)
          ..strokeWidth = (shaftW * 1.45).clamp(1.6, 3.8)
          ..strokeCap = StrokeCap.butt;
        final gripL1 = Offset.lerp(pTipL.pt, pTipR.pt, 0.29)!;
        final gripL2 = Offset.lerp(pTipL.pt, pTipR.pt, 0.35)!;
        final gripR1 = Offset.lerp(pTipL.pt, pTipR.pt, 0.65)!;
        final gripR2 = Offset.lerp(pTipL.pt, pTipR.pt, 0.71)!;
        canvas.drawLine(gripL1, gripL2, _strokePaint);
        canvas.drawLine(gripR1, gripR2, _strokePaint);
      }

      // Pales asymétriques profilées (forme wing / cuillère avec arête centrale)
      final dx = pTipR.pt.dx - pTipL.pt.dx;
      final dy = pTipR.pt.dy - pTipL.pt.dy;
      final shaftLen = math.sqrt(dx * dx + dy * dy);
      if (shaftLen > 2.0) {
        final ux = dx / shaftLen;
        final uy = dy / shaftLen;
        final bladeLen = (pHead.scale * 0.42).clamp(4.8, 19.0);
        final bladeW = (bladeLen * 0.40).clamp(2.0, 7.6);

        final leftSub = wTipL.y < 0.0;
        final rightSub = wTipR.y < 0.0;

        _drawProfiledBlade(
          canvas,
          tip: pTipL.pt,
          dirX: -ux,
          dirY: -uy,
          length: bladeLen,
          width: bladeW,
          color: bladeCol,
          opacity: leftSub ? opacity * 0.42 : opacity,
          detailed: detailed,
          flipAsymmetry: -1.0,
          submerged: leftSub,
        );
        _drawProfiledBlade(
          canvas,
          tip: pTipR.pt,
          dirX: ux,
          dirY: uy,
          length: bladeLen,
          width: bladeW,
          color: bladeCol,
          opacity: rightSub ? opacity * 0.42 : opacity,
          detailed: detailed,
          flipAsymmetry: 1.0,
          submerged: rightSub,
        );
      }
    }

    return pHead.pt;
  }

  /// Dessine une moitié du manche et place un ménisque d'écume si la pale entre sous `y = 0.0`.
  void _drawShaftHalf(
    Canvas canvas,
    Vec3 wCenter,
    Vec3 wTip,
    Color shaftCol,
    double shaftW,
    double opacity,
    bool detailed,
  ) {
    final pC = project(wCenter);
    final pT = project(wTip);
    if (pC == null || pT == null) return;

    if (wTip.y < 0.0 && wCenter.y > 0.02) {
      final t = (wCenter.y / (wCenter.y - wTip.y)).clamp(0.05, 0.98);
      final wEntry = Vec3(
        wCenter.x + (wTip.x - wCenter.x) * t,
        0.01,
        wCenter.z + (wTip.z - wCenter.z) * t,
      );
      final pEntry = project(wEntry);
      if (pEntry != null) {
        // Partie émergée nette
        _strokePaint
          ..color = shaftCol
          ..strokeWidth = shaftW
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(pC.pt, pEntry.pt, _strokePaint);

        // Segment immergé atténué sous la surface
        _strokePaint
          ..color = const Color(0xFF0E3A4A).withOpacity(0.45 * opacity)
          ..strokeWidth = shaftW * 0.9;
        canvas.drawLine(pEntry.pt, pT.pt, _strokePaint);

        // Ménisque d'écume au point exact de pénétration dans l'eau
        if (detailed) {
          final rx = (pEntry.scale * 0.22).clamp(2.8, 12.0);
          final ry = (rx * 0.36).clamp(1.2, 4.8);
          _fillPaint.color = const Color(0xFFE0F7FA).withOpacity(0.55 * opacity);
          canvas.drawOval(
            Rect.fromCenter(center: pEntry.pt, width: rx * 1.4, height: ry * 1.4),
            _fillPaint,
          );
          _strokePaint
            ..color = Colors.white.withOpacity(0.82 * opacity)
            ..strokeWidth = 1.0;
          canvas.drawOval(
            Rect.fromCenter(center: pEntry.pt, width: rx * 2.0, height: ry * 2.0),
            _strokePaint,
          );
        }
        return;
      }
    }

    _strokePaint
      ..color = shaftCol
      ..strokeWidth = shaftW
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(pC.pt, pT.pt, _strokePaint);
  }

  /// Dessine une pale ergonomique asymétrique (type wing/cuillère) avec arête centrale
  /// et finition bicolore cohérente avec le kayak.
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
    required double flipAsymmetry,
    bool submerged = false,
  }) {
    final nx = -dirY * flipAsymmetry;
    final ny = dirX * flipAsymmetry;

    final neck = Offset(tip.dx + dirX * length * 0.14, tip.dy + dirY * length * 0.14);
    final midLead = Offset(
      tip.dx + dirX * length * 0.56 + nx * width * 1.18,
      tip.dy + dirY * length * 0.56 + ny * width * 1.18,
    );
    final midTrail = Offset(
      tip.dx + dirX * length * 0.66 - nx * width * 0.78,
      tip.dy + dirY * length * 0.66 - ny * width * 0.78,
    );
    final end = Offset(
      tip.dx + dirX * length + nx * width * 0.16,
      tip.dy + dirY * length + ny * width * 0.16,
    );

    _path
      ..reset()
      ..moveTo(tip.dx, tip.dy)
      ..quadraticBezierTo(neck.dx + nx * width * 0.35, neck.dy + ny * width * 0.35, midLead.dx, midLead.dy)
      ..quadraticBezierTo(
        end.dx + nx * width * 0.48 - dirX * length * 0.08,
        end.dy + ny * width * 0.48 - dirY * length * 0.08,
        end.dx,
        end.dy,
      )
      ..quadraticBezierTo(midTrail.dx, midTrail.dy, tip.dx, tip.dy)
      ..close();

    final tipTone = submerged
        ? Color.lerp(color, const Color(0xFF0A3244), 0.55)!
        : Color.lerp(color, const Color(0xFF0F172A), 0.24)!;
    if (detailed) {
      _fillPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [color.withOpacity(opacity), tipTone.withOpacity(opacity)],
      ).createShader(Rect.fromPoints(tip, end));
    } else {
      _fillPaint.shader = null;
      _fillPaint.color = color.withOpacity(opacity);
    }
    canvas.drawPath(_path, _fillPaint);
    _fillPaint.shader = null;

    if (detailed) {
      // Arête centrale (dièdre discret)
      _strokePaint
        ..color = Colors.white.withOpacity((submerged ? 0.24 : 0.68) * opacity)
        ..strokeWidth = 0.85
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(tip.dx + dirX * length * 0.12, tip.dy + dirY * length * 0.12),
        Offset(tip.dx + dirX * length * 0.88 + nx * width * 0.10, tip.dy + dirY * length * 0.88 + ny * width * 0.10),
        _strokePaint,
      );

      // Bordure fine bicolore
      _strokePaint
        ..color = Colors.white.withOpacity((submerged ? 0.22 : 0.52) * opacity)
        ..strokeWidth = 0.75;
      canvas.drawPath(_path, _strokePaint);
    }
  }

  /// LOD 2 (> 98m) : silhouette ultra-nette et performante pour les concurrents lointains.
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

    final pHead = project(Vec3(x, 0.95 + bob, z)) ?? pBow;
    _fillPaint.color = theme
        .applyFog(isAbandoned ? const Color(0xFFFCA5A5) : kayak.bladeColor, depth)
        .withOpacity(opacity);
    canvas.drawCircle(pHead.pt, (pHead.scale * 0.18).clamp(1.6, 4.2), _fillPaint);

    return pHead.pt;
  }
}
