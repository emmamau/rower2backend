import 'dart:math' as math;
import 'package:flutter/material.dart';

class MinimapRacer {
  final String userId;
  final String name;
  final double dist;
  final Color color;
  final bool isSelf;

  const MinimapRacer({
    required this.userId,
    required this.name,
    required this.dist,
    required this.color,
    required this.isSelf,
  });
}

class MinimapFrame {
  final List<MinimapRacer> racers;
  final int targetDistance;
  final String followedId;
  final double viewStartM;
  final double viewEndM;

  const MinimapFrame({
    required this.racers,
    required this.targetDistance,
    required this.followedId,
    required this.viewStartM,
    required this.viewEndM,
  });
}

/// Mini-map tactique (0 m → targetDistance) fidèle au frontweb.
class RaceMinimap extends StatelessWidget {
  final MinimapFrame frame;
  final double heightPx;
  final double widthPx;
  final bool vertical;
  final ValueChanged<String>? onRacerSelect;

  static const double _pad = 14.0;
  static const double _hitRadiusPx = 24.0;

  const RaceMinimap({
    super.key,
    required this.frame,
    this.heightPx = 44.0,
    this.widthPx = 38.0,
    this.vertical = false,
    this.onRacerSelect,
  });

  static double distToX(double distM, int targetM, double width, double pad) {
    final t = targetM > 0 ? (distM / targetM).clamp(0.0, 1.0) : 0.0;
    return pad + t * math.max(1.0, width - pad * 2);
  }

  static double distToY(double distM, int targetM, double height, double pad) {
    final t = targetM > 0 ? (distM / targetM).clamp(0.0, 1.0) : 0.0;
    return height - pad - t * math.max(1.0, height - pad * 2);
  }

  String? _pickRacer(double tapPos, double axisLen) {
    String? bestId;
    double bestDist = _hitRadiusPx;
    for (final r in frame.racers) {
      final coord = vertical
          ? distToY(r.dist, frame.targetDistance, axisLen, _pad)
          : distToX(r.dist, frame.targetDistance, axisLen, _pad);
      final d = (coord - tapPos).abs();
      if (d <= bestDist) {
        bestDist = d;
        bestId = r.userId;
      }
    }
    return bestId;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: vertical ? double.infinity : heightPx,
      width: vertical ? widthPx : double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = vertical ? widthPx : constraints.maxWidth;
          final h = vertical ? constraints.maxHeight : heightPx;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              final id = vertical
                  ? _pickRacer(details.localPosition.dy, h)
                  : _pickRacer(details.localPosition.dx, w);
              if (id != null) {
                onRacerSelect?.call(id);
              }
            },
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size(w, h),
                painter: _RaceMinimapPainter(frame: frame, vertical: vertical),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RaceMinimapPainter extends CustomPainter {
  final MinimapFrame frame;
  final bool vertical;
  static final Map<String, TextPainter> _textCache = {};

  _RaceMinimapPainter({required this.frame, this.vertical = false});

  static TextPainter _cachedText(String key, String text, TextStyle style) {
    final existing = _textCache[key];
    if (existing != null) return existing;
    if (_textCache.length > 64) {
      for (final old in _textCache.values) {
        old.dispose();
      }
      _textCache.clear();
    }
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    _textCache[key] = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (vertical) {
      _paintVertical(canvas, size);
      return;
    }
    final w = size.width;
    final h = size.height;
    const pad = RaceMinimap._pad;
    final trackY = (h * 0.55).roundToDouble();

    double toX(double d) => RaceMinimap.distToX(d, frame.targetDistance, w, pad);

    // Fond de la barre
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xE0060D1D),
    );
    canvas.drawLine(
      Offset(0, h - 0.5),
      Offset(w, h - 0.5),
      Paint()
        ..color = const Color(0x5900F0FF)
        ..strokeWidth = 1,
    );

    // Rail 0 m -> arrivée
    canvas.drawLine(
      Offset(toX(0), trackY),
      Offset(toX(frame.targetDistance.toDouble()), trackY),
      Paint()
        ..color = const Color(0x4700F0FF)
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    // Fenêtre visible de la caméra
    final vx0 = toX(frame.viewStartM);
    final vx1 = toX(frame.viewEndM);
    final vw = math.max(4.0, vx1 - vx0);
    final viewRect = Rect.fromLTWH(vx0, trackY - 12, vw, 24);
    canvas.drawRect(viewRect, Paint()..color = const Color(0x2400F0FF));
    canvas.drawRect(
      viewRect,
      Paint()
        ..color = const Color(0xBF00F0FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Départ & Arrivée
    canvas.drawRect(
      Rect.fromLTWH(toX(0) - 1.5, trackY - 12, 3, 24),
      Paint()..color = const Color(0xFFCBD5E1),
    );
    canvas.drawRect(
      Rect.fromLTWH(toX(frame.targetDistance.toDouble()) - 1.5, trackY - 12, 3, 24),
      Paint()..color = const Color(0xFFFFE600),
    );

    // Graduations 500 m
    final gradPaint = Paint()..color = const Color(0x8CE2E8F0);
    for (int m = 500; m < frame.targetDistance; m += 500) {
      final gx = toX(m.toDouble());
      canvas.drawRect(Rect.fromLTWH(gx - 0.5, trackY - 5, 1, 10), gradPaint);
      if (frame.targetDistance >= 1000 && w > 280) {
        final tp = _cachedText(
          'grad_$m',
          '$m',
          const TextStyle(
            color: Color(0x8CE2E8F0),
            fontSize: 9,
            fontWeight: FontWeight.w600,
            fontFamily: 'monospace',
          ),
        );
        tp.paint(canvas, Offset(gx - tp.width / 2, h - 12));
      }
    }

    // Coureurs (le suivi dessiné par-dessus)
    final ordered = [...frame.racers]..sort(
        (a, b) => (a.userId == frame.followedId ? 1 : 0) - (b.userId == frame.followedId ? 1 : 0),
      );

    for (final r in ordered) {
      final x = toX(r.dist);
      final followed = r.userId == frame.followedId;
      final radius = followed ? 6.5 : (r.isSelf ? 5.5 : 4.5);

      if (followed) {
        canvas.drawCircle(
          Offset(x, trackY),
          radius + 3,
          Paint()
            ..color = const Color(0x5500F0FF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5,
        );
      }

      canvas.drawCircle(
        Offset(x, trackY),
        radius,
        Paint()..color = r.isSelf ? const Color(0xFF00E5FF) : r.color,
      );
      canvas.drawCircle(
        Offset(x, trackY),
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // Nom du kayak suivi
    final fb = frame.racers.where((r) => r.userId == frame.followedId).firstOrNull;
    if (fb != null) {
      final x = toX(fb.dist);
      final label = fb.name.length > 14 ? '${fb.name.substring(0, 13)}…' : fb.name;
      final tp = _cachedText(
        'name_$label',
        label,
        const TextStyle(
          color: Color(0xFF00F0FF),
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      );
      double lx = x - tp.width / 2;
      if (x > w * 0.8) lx = x - tp.width;
      if (x < w * 0.2) lx = x;
      lx = lx.clamp(4.0, math.max(4.0, w - tp.width - 4));
      tp.paint(canvas, Offset(lx, 2));
    }
  }

  void _paintVertical(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const pad = RaceMinimap._pad;
    final trackX = (w * 0.56).roundToDouble();
    double toY(double d) => RaceMinimap.distToY(d, frame.targetDistance, h, pad);

    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xE0060D1D));
    canvas.drawLine(
      const Offset(0.5, 0),
      Offset(0.5, h),
      Paint()
        ..color = const Color(0x5900F0FF)
        ..strokeWidth = 1,
    );

    canvas.drawLine(
      Offset(trackX, toY(0)),
      Offset(trackX, toY(frame.targetDistance.toDouble())),
      Paint()
        ..color = const Color(0x4700F0FF)
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    final vyTop = toY(frame.viewEndM);
    final vyBot = toY(frame.viewStartM);
    final vh = math.max(6.0, vyBot - vyTop);
    final viewRect = Rect.fromLTWH(trackX - 9, vyTop, 18, vh);
    canvas.drawRect(viewRect, Paint()..color = const Color(0x2400F0FF));
    canvas.drawRect(
      viewRect,
      Paint()
        ..color = const Color(0xBF00F0FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    canvas.drawRect(Rect.fromLTWH(trackX - 9, toY(0) - 1.5, 18, 3), Paint()..color = const Color(0xFFCBD5E1));
    canvas.drawRect(
      Rect.fromLTWH(trackX - 9, toY(frame.targetDistance.toDouble()) - 1.5, 18, 3),
      Paint()..color = const Color(0xFFFFE600),
    );

    final gradPaint = Paint()..color = const Color(0x8CE2E8F0);
    for (int m = 500; m < frame.targetDistance; m += 500) {
      canvas.drawRect(Rect.fromLTWH(trackX - 4, toY(m.toDouble()) - 0.5, 8, 1), gradPaint);
    }

    final ordered = [...frame.racers]..sort(
        (a, b) => (a.userId == frame.followedId ? 1 : 0) - (b.userId == frame.followedId ? 1 : 0),
      );
    for (final r in ordered) {
      final y = toY(r.dist);
      final followed = r.userId == frame.followedId;
      final radius = followed ? 6.0 : (r.isSelf ? 5.0 : 4.2);
      if (followed) {
        canvas.drawCircle(
          Offset(trackX, y),
          radius + 2.5,
          Paint()
            ..color = const Color(0x5500F0FF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0,
        );
      }
      canvas.drawCircle(
        Offset(trackX, y),
        radius,
        Paint()..color = r.isSelf ? const Color(0xFF00E5FF) : r.color,
      );
      canvas.drawCircle(
        Offset(trackX, y),
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RaceMinimapPainter oldDelegate) => true;
}
