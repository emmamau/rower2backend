import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/live_racer_metric.dart';

/// Catégorie visuelle d'un concurrent sur le mini-radar tactique.
enum RadarBlipKind {
  other,
  close,
  leader,
  myBoat,
}

/// Position projetée d'un concurrent dans le repère normalisé du radar
/// (`normX`, `normY` dans le disque unité `x^2 + y^2 <= 1`).
class RadarBlip {
  final String userId;
  final double normX;
  final double normY;
  final double deltaDistanceM;
  final RadarBlipKind kind;
  final bool isClamped;

  const RadarBlip({
    required this.userId,
    required this.normX,
    required this.normY,
    required this.deltaDistanceM,
    required this.kind,
    required this.isClamped,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RadarBlip &&
        other.userId == userId &&
        (other.normX - normX).abs() < 0.002 &&
        (other.normY - normY).abs() < 0.002 &&
        other.kind == kind &&
        other.isClamped == isClamped;
  }

  @override
  int get hashCode => Object.hash(
        userId,
        (normX * 500).round(),
        (normY * 500).round(),
        kind,
        isClamped,
      );
}

/// Instantané immuable prêt à être peint par [_RaceRadarPainter].
class RadarSnapshot {
  final List<RadarBlip> blips;
  final int rangeMeters;
  final bool referenceIsMe;
  final bool hasReferenceBoat;
  final int closeCount;

  /// Distance parcourue par le bateau de référence (celui au centre du radar).
  final double referenceDistanceM;

  /// Distance cible de la course. `0` (rame libre) masque la jauge.
  final double targetDistanceM;

  const RadarSnapshot({
    required this.blips,
    required this.rangeMeters,
    required this.referenceIsMe,
    required this.hasReferenceBoat,
    required this.closeCount,
    this.referenceDistanceM = 0.0,
    this.targetDistanceM = 0.0,
  });

  /// Avancement 0..1 vers la cible, ou `null` quand il n'y a rien à jauger.
  double? get progress {
    if (!hasReferenceBoat || !targetDistanceM.isFinite || targetDistanceM <= 0) {
      return null;
    }
    return (referenceDistanceM / targetDistanceM).clamp(0.0, 1.0).toDouble();
  }

  /// Pourcentage entier, tronqué pour n'afficher 100 qu'à l'arrivée.
  int? get progressPercent {
    final p = progress;
    return p == null ? null : (p * 100).floor();
  }

  static bool _isSameUserId(String a, String b) {
    final ca = a.trim().toLowerCase();
    final cb = b.trim().toLowerCase();
    return ca.isNotEmpty && ca == cb;
  }

  /// Construit la projection radar centrée sur le bateau suivi (ou le joueur).
  /// Les bateaux abandonnés (DNF) sont exclus pour garder la lecture tactique claire.
  factory RadarSnapshot.fromRacers({
    required List<LiveRacerMetric> racers,
    required String myUserId,
    String? followedUserId,
    required int rangeMeters,
    double closeThresholdM = 20.0,
    double targetDistanceM = 0.0,
  }) {
    final safeRange = rangeMeters > 0 ? rangeMeters : 150;
    final activeRacers = <LiveRacerMetric>[];
    final resolvedLanes = <String, int>{};
    final usedLanes = <int>{};
    var maxLane = 8;

    for (final r in racers) {
      if (r.isAbandoned) continue;
      activeRacers.add(r);
      var lane = r.lane > 0 ? r.lane : 0;
      if (lane <= 0 || usedLanes.contains(lane)) {
        lane = 1;
        while (usedLanes.contains(lane)) {
          lane++;
        }
      }
      usedLanes.add(lane);
      resolvedLanes[r.userId] = lane;
      if (lane > maxLane) {
        maxLane = lane;
      }
    }

    if (activeRacers.isEmpty) {
      return RadarSnapshot(
        blips: const [],
        rangeMeters: safeRange,
        referenceIsMe: true,
        hasReferenceBoat: false,
        closeCount: 0,
      );
    }

    LiveRacerMetric? leader;
    LiveRacerMetric? followedBoat;
    LiveRacerMetric? myBoat;

    for (final r in activeRacers) {
      final safeDist = r.exactDist.isFinite ? r.exactDist : 0.0;
      final leaderDist = leader != null && leader.exactDist.isFinite
          ? leader.exactDist
          : -1.0;
      if (leader == null || safeDist > leaderDist) {
        leader = r;
      }
      if (followedUserId != null &&
          followedUserId.trim().isNotEmpty &&
          _isSameUserId(r.userId, followedUserId)) {
        followedBoat = r;
      }
      if (_isSameUserId(r.userId, myUserId)) {
        myBoat = r;
      }
    }

    final refBoat = followedBoat ?? myBoat ?? leader!;
    final refDist = refBoat.exactDist.isFinite ? refBoat.exactDist : 0.0;
    final refLane = resolvedLanes[refBoat.userId] ?? 1;
    final refIsMe = _isSameUserId(refBoat.userId, myUserId);
    final leaderId = leader?.userId;

    // Échelle latérale adaptative bornée : minimum ±4 couloirs, plafonnée à ±50 couloirs (jusqu'à 100 kayaks).
    final halfLaneSpan = math.max(4.0, math.min(50.0, (maxLane - 1) * 0.5));

    final blips = <RadarBlip>[];
    var closeCount = 0;

    for (final r in activeRacers) {
      if (_isSameUserId(r.userId, refBoat.userId)) continue;

      final dist = r.exactDist.isFinite ? r.exactDist : 0.0;
      final lane = resolvedLanes[r.userId] ?? 1;
      final deltaDist = dist - refDist;
      final deltaLane = (lane - refLane).toDouble();

      var normX = deltaLane / halfLaneSpan;
      // Devant (deltaDist > 0) => vers le haut du radar (normY < 0)
      var normY = -deltaDist / safeRange;

      final magSq = normX * normX + normY * normY;
      var isClamped = false;
      if (magSq > 1.0) {
        final invMag = 1.0 / math.sqrt(magSq);
        normX *= invMag;
        normY *= invMag;
        isClamped = true;
      }

      final isClose = deltaDist.abs() <= closeThresholdM;
      if (isClose) {
        closeCount++;
      }

      final isMyBoat = !refIsMe && _isSameUserId(r.userId, myUserId);
      final isLeader = leaderId != null && _isSameUserId(r.userId, leaderId);

      final RadarBlipKind kind;
      if (isMyBoat) {
        kind = RadarBlipKind.myBoat;
      } else if (isLeader) {
        kind = RadarBlipKind.leader;
      } else if (isClose) {
        kind = RadarBlipKind.close;
      } else {
        kind = RadarBlipKind.other;
      }

      blips.add(
        RadarBlip(
          userId: r.userId,
          normX: normX,
          normY: normY,
          deltaDistanceM: deltaDist,
          kind: kind,
          isClamped: isClamped,
        ),
      );
    }

    // Z-order : autres -> proches -> leader -> mon bateau (en mode spectateur)
    blips.sort((a, b) => a.kind.index.compareTo(b.kind.index));

    return RadarSnapshot(
      blips: blips,
      rangeMeters: safeRange,
      referenceIsMe: refIsMe,
      hasReferenceBoat: true,
      closeCount: closeCount,
      referenceDistanceM: refDist,
      targetDistanceM: targetDistanceM,
    );
  }

  bool sameVisualStateAs(RadarSnapshot other) {
    if (rangeMeters != other.rangeMeters ||
        referenceIsMe != other.referenceIsMe ||
        hasReferenceBoat != other.hasReferenceBoat ||
        closeCount != other.closeCount ||
        progressPercent != other.progressPercent ||
        // Pas de 1/360 de tour : en dessous, l'arc ne bouge pas visiblement
        ((progress ?? 0) * 360).floor() !=
            ((other.progress ?? 0) * 360).floor() ||
        blips.length != other.blips.length) {
      return false;
    }
    for (int i = 0; i < blips.length; i++) {
      if (blips[i] != other.blips[i]) return false;
    }
    return true;
  }
}

/// Mini-radar tactique circulaire superposé dans la vue 3D de RowerRace.
/// Un tap permet de basculer la portée (50m ↔ 150m ↔ 300m).
class RaceRadarWidget extends StatelessWidget {
  final List<LiveRacerMetric> racers;
  final String myUserId;
  final String? followedUserId;
  final int rangeMeters;
  final VoidCallback onCycleRange;
  final double targetDistanceM;

  /// Largeur ajoutée de chaque côté du radar pour la jauge de progression.
  static const double gaugeInset = 8.0;

  const RaceRadarWidget({
    super.key,
    required this.racers,
    required this.myUserId,
    this.followedUserId,
    this.rangeMeters = 150,
    required this.onCycleRange,
    this.targetDistanceM = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final isLandscapeMobile =
        mq.orientation == Orientation.landscape && mq.size.shortestSide < 600;
    final diameter = isLandscapeMobile ? 104.0 : 116.0;

    final snapshot = RadarSnapshot.fromRacers(
      racers: racers,
      myUserId: myUserId,
      followedUserId: followedUserId,
      rangeMeters: rangeMeters,
      targetDistanceM: targetDistanceM,
    );
    final outerDiameter =
        snapshot.progress == null ? diameter : diameter + gaugeInset * 2;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onCycleRange,
      child: SizedBox(
        width: outerDiameter,
        height: outerDiameter,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(outerDiameter, outerDiameter),
            painter: _RaceRadarPainter(snapshot: snapshot),
          ),
        ),
      ),
    );
  }
}

class _RaceRadarPainter extends CustomPainter {
  final RadarSnapshot snapshot;

  // Paints pré-alloués (zéro allocation lourde dans paint())
  static final Paint _bgPaint = Paint()
    ..color = const Color(0xB30B132B)
    ..style = PaintingStyle.fill;

  static final Paint _outerGlowPaint = Paint()
    ..color = const Color(0x3822D3EE)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.0;

  static final Paint _borderPaint = Paint()
    ..color = const Color(0xCC22D3EE)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.3;

  static final Paint _ringPaint = Paint()
    ..color = const Color(0x2E22D3EE)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.85;

  static final Paint _gridPaint = Paint()
    ..color = const Color(0x2222D3EE)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.8;

  static final Paint _wedgePaint = Paint()
    ..color = const Color(0x1422D3EE)
    ..style = PaintingStyle.fill;

  static final Paint _refCyanPaint = Paint()
    ..color = const Color(0xFF22D3EE)
    ..style = PaintingStyle.fill;

  static final Paint _refCyanHaloPaint = Paint()
    ..color = const Color(0x4522D3EE)
    ..style = PaintingStyle.fill;

  static final Paint _refGoldPaint = Paint()
    ..color = const Color(0xFFFACC15)
    ..style = PaintingStyle.fill;

  static final Paint _refGoldHaloPaint = Paint()
    ..color = const Color(0x45FACC15)
    ..style = PaintingStyle.fill;

  static final Paint _leaderPaint = Paint()
    ..color = const Color(0xFFFACC15)
    ..style = PaintingStyle.fill;

  static final Paint _leaderHaloPaint = Paint()
    ..color = const Color(0x42FACC15)
    ..style = PaintingStyle.fill;

  static final Paint _closePaint = Paint()
    ..color = const Color(0xFFFB7185)
    ..style = PaintingStyle.fill;

  static final Paint _closeHaloPaint = Paint()
    ..color = const Color(0x40FB7185)
    ..style = PaintingStyle.fill;

  static final Paint _otherPaint = Paint()
    ..color = const Color(0xCC94A3B8)
    ..style = PaintingStyle.fill;

  static final Paint _otherClampedPaint = Paint()
    ..color = const Color(0x8894A3B8)
    ..style = PaintingStyle.fill;

  static final Paint _whiteStrokePaint = Paint()
    ..color = const Color(0xE6FFFFFF)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.9;

  static final Paint _pillBgPaint = Paint()
    ..color = const Color(0xB8060D1D)
    ..style = PaintingStyle.fill;

  static final Paint _gaugeTrackPaint = Paint()
    ..color = const Color(0xB30B132B)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 5.0;

  static final Paint _gaugeCyanPaint = Paint()
    ..color = const Color(0xFF22D3EE)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 5.0;

  static final Paint _gaugeGoldPaint = Paint()
    ..color = const Color(0xFFFACC15)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 5.0;

  static final Map<int, TextPainter> _percentCache = {};

  static final Map<String, TextPainter> _textCache = {};

  _RaceRadarPainter({required this.snapshot});

  static TextPainter _cachedLegend(int rangeMeters, int closeCount) {
    final key = '${rangeMeters}_$closeCount';
    final existing = _textCache[key];
    if (existing != null) return existing;

    if (_textCache.length > 48) {
      for (final old in _textCache.values) {
        old.dispose();
      }
      _textCache.clear();
    }

    final spans = <InlineSpan>[
      TextSpan(
        text: '${rangeMeters}m',
        style: const TextStyle(
          color: Color(0xE6E2E8F0),
          fontSize: 9.0,
          fontWeight: FontWeight.w800,
          fontFamily: 'monospace',
          letterSpacing: 0.2,
        ),
      ),
    ];

    if (closeCount > 0) {
      spans.add(
        TextSpan(
          text: ' •$closeCount',
          style: const TextStyle(
            color: Color(0xFFFB7185),
            fontSize: 9.0,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
          ),
        ),
      );
    }

    final tp = TextPainter(
      text: TextSpan(children: spans),
      textDirection: TextDirection.ltr,
    )..layout();
    _textCache[key] = tp;
    return tp;
  }

  static TextPainter _cachedPercent(int percent) {
    return _percentCache.putIfAbsent(
      percent,
      () => TextPainter(
        text: TextSpan(
          text: '$percent%',
          style: const TextStyle(
            color: Color(0xE6E2E8F0),
            fontSize: 9.0,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final progress = snapshot.progress;
    final outerRadius = math.min(size.width, size.height) * 0.5;
    final radius = progress == null
        ? outerRadius
        : outerRadius - RaceRadarWidget.gaugeInset;
    if (radius <= 4.0) return;

    final center = Offset(size.width * 0.5, size.height * 0.5);
    final innerRadius = radius - 1.5;
    final plotRadius = radius - 6.0;

    // 1. Fond circulaire translucide
    canvas.drawCircle(center, innerRadius, _bgPaint);

    // 2. Cône directionnel avant (secteur 60° vers le haut)
    final wedgeRect = Rect.fromCircle(center: center, radius: innerRadius);
    canvas.drawArc(
      wedgeRect,
      -math.pi * 0.5 - math.pi / 6,
      math.pi / 3,
      true,
      _wedgePaint,
    );

    // 3. Cercles concentriques de distance (33% et 66%) + réticule nautique
    canvas.drawCircle(center, plotRadius * 0.34, _ringPaint);
    canvas.drawCircle(center, plotRadius * 0.68, _ringPaint);

    canvas.drawLine(
      Offset(center.dx, center.dy - innerRadius + 2),
      Offset(center.dx, center.dy + innerRadius - 2),
      _gridPaint,
    );
    canvas.drawLine(
      Offset(center.dx - innerRadius + 2, center.dy),
      Offset(center.dx + innerRadius - 2, center.dy),
      _gridPaint,
    );

    // 4. Bordure cyan lumineuse
    canvas.drawCircle(center, innerRadius, _outerGlowPaint);
    canvas.drawCircle(center, innerRadius, _borderPaint);

    // Jauge de progression : anneau autour du radar, départ à midi, sens horaire.
    // Dessinée avant les pastilles pour que le % ne masque jamais un concurrent.
    if (progress != null) {
      final gaugeRadius = outerRadius - 3.0;
      canvas.drawCircle(center, gaugeRadius, _gaugeTrackPaint);
      if (progress > 0) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: gaugeRadius),
          -math.pi * 0.5,
          math.pi * 2 * progress,
          false,
          snapshot.referenceIsMe ? _gaugeCyanPaint : _gaugeGoldPaint,
        );
      }

      final percent = _cachedPercent(snapshot.progressPercent!);
      final percentTop = center.dy - innerRadius + 5.0;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            center.dx - percent.width * 0.5 - 5.0,
            percentTop,
            percent.width + 10.0,
            percent.height + 3.0,
          ),
          const Radius.circular(6.0),
        ),
        _pillBgPaint,
      );
      percent.paint(
        canvas,
        Offset(center.dx - percent.width * 0.5, percentTop + 1.5),
      );
    }

    // 5. Pastilles des concurrents
    for (final blip in snapshot.blips) {
      final pos = Offset(
        center.dx + blip.normX * plotRadius,
        center.dy + blip.normY * plotRadius,
      );

      switch (blip.kind) {
        case RadarBlipKind.other:
          final r = blip.isClamped ? 2.1 : 2.8;
          canvas.drawCircle(
            pos,
            r,
            blip.isClamped ? _otherClampedPaint : _otherPaint,
          );
          break;
        case RadarBlipKind.close:
          final r = blip.isClamped ? 2.7 : 3.8;
          if (!blip.isClamped) {
            canvas.drawCircle(pos, r + 2.4, _closeHaloPaint);
          }
          canvas.drawCircle(pos, r, _closePaint);
          break;
        case RadarBlipKind.leader:
          final r = blip.isClamped ? 3.1 : 4.2;
          canvas.drawCircle(pos, r + 2.4, _leaderHaloPaint);
          canvas.drawCircle(pos, r, _leaderPaint);
          if (!blip.isClamped) {
            canvas.drawCircle(pos, r, _whiteStrokePaint);
          }
          break;
        case RadarBlipKind.myBoat:
          final r = blip.isClamped ? 3.1 : 4.2;
          canvas.drawCircle(pos, r + 2.8, _refCyanHaloPaint);
          canvas.drawCircle(pos, r, _refCyanPaint);
          canvas.drawCircle(pos, r, _whiteStrokePaint);
          break;
      }
    }

    // 6. Bateau de référence au centre (triangle orienté vers le haut)
    if (snapshot.hasReferenceBoat) {
      final isMe = snapshot.referenceIsMe;
      canvas.drawCircle(
        center,
        7.5,
        isMe ? _refCyanHaloPaint : _refGoldHaloPaint,
      );
      final tri = Path()
        ..moveTo(center.dx, center.dy - 5.2)
        ..lineTo(center.dx - 4.0, center.dy + 3.6)
        ..lineTo(center.dx, center.dy + 1.8)
        ..lineTo(center.dx + 4.0, center.dy + 3.6)
        ..close();
      canvas.drawPath(tri, isMe ? _refCyanPaint : _refGoldPaint);
      canvas.drawPath(tri, _whiteStrokePaint);
    }

    // 7. Légende discrète en bas du cercle (portée active + compteur proche)
    final legend = _cachedLegend(snapshot.rangeMeters, snapshot.closeCount);
    final pillW = legend.width + 10.0;
    final pillH = legend.height + 3.0;
    final pillLeft = center.dx - pillW * 0.5;
    final pillTop = center.dy + innerRadius - pillH - 4.0;
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(pillLeft, pillTop, pillW, pillH),
      const Radius.circular(6.0),
    );
    canvas.drawRRect(pillRect, _pillBgPaint);
    legend.paint(
      canvas,
      Offset(center.dx - legend.width * 0.5, pillTop + 1.5),
    );
  }

  @override
  bool shouldRepaint(covariant _RaceRadarPainter oldDelegate) {
    return !snapshot.sameVisualStateAs(oldDelegate.snapshot);
  }
}
