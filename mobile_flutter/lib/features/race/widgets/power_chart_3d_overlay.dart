import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/metric_trend_tracker.dart';
import '../models/regatta_preferences.dart';
import '../models/stroke_power_tracker.dart';

/// Popup de suivi de la puissance instantanée coup par coup dans la vue 3D.
/// Affiché sur la moitié droite de l'écran, juste au-dessus du HUD inférieur,
/// sur une hauteur d'un cinquième de l'écran.
class PowerChart3DOverlay extends ConsumerWidget {
  final List<StrokePowerSample> samples;
  final int currentPowerWatts;
  final int? windowAvgWatts;
  final int? windowPeakWatts;
  final int strokesWindow;
  final PowerChartType3D chartType;
  final double width;
  final double height;
  final VoidCallback onCycleScale;
  final VoidCallback onCycleChartType;
  final VoidCallback onClose;

  const PowerChart3DOverlay({
    super.key,
    required this.samples,
    required this.currentPowerWatts,
    required this.windowAvgWatts,
    required this.windowPeakWatts,
    required this.strokesWindow,
    required this.chartType,
    required this.width,
    required this.height,
    required this.onCycleScale,
    required this.onCycleChartType,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final latestWatts = currentPowerWatts > 0
        ? currentPowerWatts
        : (samples.isNotEmpty ? samples.last.watts : 0);
    final activeZoneColor = latestWatts > 0
        ? effortZoneColor(classifyEffortZone(latestWatts))
        : AppColors.cyan;

    return Container(
      key: const Key('power_chart_3d_popup'),
      width: width,
      height: height,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF070F1F).withOpacity(0.84),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: activeZoneColor.withOpacity(0.55),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.50),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 20,
            child: Row(
              children: [
                Icon(
                  Icons.bolt_rounded,
                  color: activeZoneColor,
                  size: 13,
                ),
                const SizedBox(width: 2),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          latestWatts > 0 ? '${latestWatts}W' : '--W',
                          style: TextStyle(
                            color: activeZoneColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            fontFamily: 'monospace',
                          ),
                        ),
                        if (windowAvgWatts != null && windowAvgWatts! > 0) ...[
                          const SizedBox(width: 6),
                          Text(
                            '${i18n.t('race_3d_power_chart_avg')} ${windowAvgWatts}W',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _CompactChartChip(
                  key: const Key('power_chart_3d_scale_btn'),
                  icon: Icons.straighten_rounded,
                  label: '$strokesWindow ${i18n.t('race_3d_power_chart_strokes_short')}',
                  tooltip: i18n.t('race_3d_power_chart_scale_tooltip'),
                  onTap: onCycleScale,
                ),
                const SizedBox(width: 4),
                _CompactChartChip(
                  key: const Key('power_chart_3d_type_btn'),
                  icon: _chartTypeIcon(chartType),
                  label: _chartTypeLabel(chartType, i18n),
                  tooltip: i18n.t('race_3d_power_chart_type_tooltip'),
                  onTap: onCycleChartType,
                ),
                const SizedBox(width: 3),
                InkWell(
                  key: const Key('power_chart_3d_close_btn'),
                  onTap: onClose,
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(
                      Icons.close_rounded,
                      color: Colors.white54,
                      size: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          Expanded(
            child: samples.isEmpty
                ? Center(
                    child: Text(
                      i18n.t('race_3d_power_chart_waiting'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                : RepaintBoundary(
                    child: CustomPaint(
                      key: const Key('power_chart_3d_canvas'),
                      painter: PowerChart3DPainter(
                        samples: samples,
                        strokesWindow: strokesWindow,
                        chartType: chartType,
                        averageWatts: windowAvgWatts,
                      ),
                      size: Size.infinite,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static IconData _chartTypeIcon(PowerChartType3D type) {
    switch (type) {
      case PowerChartType3D.area:
        return Icons.area_chart_rounded;
      case PowerChartType3D.bars:
        return Icons.bar_chart_rounded;
      case PowerChartType3D.line:
        return Icons.show_chart_rounded;
    }
  }

  static String _chartTypeLabel(PowerChartType3D type, I18nNotifier i18n) {
    switch (type) {
      case PowerChartType3D.area:
        return i18n.t('race_3d_power_chart_type_area');
      case PowerChartType3D.bars:
        return i18n.t('race_3d_power_chart_type_bars');
      case PowerChartType3D.line:
        return i18n.t('race_3d_power_chart_type_line');
    }
  }
}

class _CompactChartChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  const _CompactChartChip({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.10),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: AppColors.cyan.withOpacity(0.45),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: AppColors.cyan, size: 11),
                const SizedBox(width: 3),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Peintre haute performance (60 FPS) pour le diagramme de puissance par coup de rame.
class PowerChart3DPainter extends CustomPainter {
  final List<StrokePowerSample> samples;
  final int strokesWindow;
  final PowerChartType3D chartType;
  final int? averageWatts;

  const PowerChart3DPainter({
    required this.samples,
    required this.strokesWindow,
    required this.chartType,
    this.averageWatts,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || size.width <= 12 || size.height <= 8) return;

    const double rightAxisWidth = 32.0;
    const double topPad = 4.0;
    const double bottomPad = 3.0;
    final chartRect = Rect.fromLTWH(
      2.0,
      topPad,
      math.max(10.0, size.width - rightAxisWidth - 4.0),
      math.max(10.0, size.height - topPad - bottomPad),
    );

    int peak = 0;
    int trough = samples.first.watts;
    for (final s in samples) {
      if (s.watts > peak) peak = s.watts;
      if (s.watts < trough) trough = s.watts;
    }
    if (averageWatts != null && averageWatts! > peak) {
      peak = averageWatts!;
    }

    final double maxY = _ceilToStep(math.max(150.0, peak * 1.12), 50.0);
    final double minY = chartType == PowerChartType3D.bars
        ? 0.0
        : (trough > 75 && (peak - trough) < maxY * 0.65
            ? math.max(0.0, _floorToStep(trough - 25.0, 50.0))
            : 0.0);
    final double spanY = math.max(50.0, maxY - minY);

    double yForWatts(double w) {
      final norm = ((w - minY) / spanY).clamp(0.0, 1.0);
      return chartRect.bottom - norm * chartRect.height;
    }

    // 1. Grille horizontale discrète + labels Watts à droite
    final gridPaint = Paint()
      ..color = Colors.white.withOpacity(0.11)
      ..strokeWidth = 0.8;

    final midWatts = ((maxY + minY) / 2).round();
    final gridLevels = <(double yVal, String text)>[
      (maxY, '${maxY.round()}'),
      (midWatts.toDouble(), '$midWatts'),
      (minY, '${minY.round()}'),
    ];

    for (final level in gridLevels) {
      final y = yForWatts(level.$1);
      canvas.drawLine(
        Offset(chartRect.left, y),
        Offset(chartRect.right, y),
        gridPaint,
      );
      _drawAxisLabel(
        canvas,
        level.$2,
        Offset(chartRect.right + 4, y),
        Colors.white54,
      );
    }

    // 2. Ligne pointillée de moyenne sur la fenêtre
    if (averageWatts != null && averageWatts! > 0) {
      final avgY = yForWatts(averageWatts!.toDouble());
      final dashPaint = Paint()
        ..color = AppColors.yellow.withOpacity(0.55)
        ..strokeWidth = 1.0;
      const double dashW = 4.0;
      const double gapW = 3.0;
      double x = chartRect.left;
      while (x < chartRect.right) {
        final endX = math.min(x + dashW, chartRect.right);
        canvas.drawLine(Offset(x, avgY), Offset(endX, avgY), dashPaint);
        x += dashW + gapW;
      }
    }

    final int slots = math.max(strokesWindow, samples.length);

    if (chartType == PowerChartType3D.bars) {
      _paintBars(canvas, chartRect, slots, yForWatts);
    } else {
      _paintLineOrArea(canvas, chartRect, slots, yForWatts);
    }
  }

  void _paintBars(
    Canvas canvas,
    Rect chartRect,
    int slots,
    double Function(double) yForWatts,
  ) {
    final slotWidth = chartRect.width / slots;
    final barWidth = math.max(2.0, slotWidth * 0.70);
    final gap = (slotWidth - barWidth) / 2.0;

    for (int i = 0; i < samples.length; i++) {
      final sample = samples[i];
      final x = chartRect.left + i * slotWidth + gap;
      final topY = yForWatts(sample.watts.toDouble());
      final barHeight = math.max(2.0, chartRect.bottom - topY);
      final isLatest = i == samples.length - 1;
      final zoneColor = effortZoneColor(classifyEffortZone(sample.watts));

      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, topY, barWidth, barHeight),
        topLeft: const Radius.circular(2.5),
        topRight: const Radius.circular(2.5),
      );

      final barPaint = Paint()
        ..color = zoneColor.withOpacity(isLatest ? 0.98 : 0.76);
      canvas.drawRRect(rect, barPaint);

      if (isLatest) {
        final borderPaint = Paint()
          ..color = Colors.white.withOpacity(0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9;
        canvas.drawRRect(rect, borderPaint);
      }
    }
  }

  void _paintLineOrArea(
    Canvas canvas,
    Rect chartRect,
    int slots,
    double Function(double) yForWatts,
  ) {
    final points = <Offset>[];
    final denom = math.max(1, slots - 1);
    for (int i = 0; i < samples.length; i++) {
      final x = slots == 1
          ? chartRect.left + chartRect.width / 2
          : chartRect.left + (i / denom) * chartRect.width;
      final y = yForWatts(samples[i].watts.toDouble());
      points.add(Offset(x, y));
    }

    final latestColor = effortZoneColor(classifyEffortZone(samples.last.watts));

    if (points.length >= 2) {
      final linePath = Path()..moveTo(points.first.dx, points.first.dy);
      for (int i = 1; i < points.length; i++) {
        linePath.lineTo(points[i].dx, points[i].dy);
      }

      if (chartType == PowerChartType3D.area) {
        final areaPath = Path.from(linePath)
          ..lineTo(points.last.dx, chartRect.bottom)
          ..lineTo(points.first.dx, chartRect.bottom)
          ..close();

        final areaPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              latestColor.withOpacity(0.42),
              AppColors.cyan.withOpacity(0.04),
            ],
          ).createShader(chartRect);
        canvas.drawPath(areaPath, areaPaint);
      }

      final strokePaint = Paint()
        ..color = chartType == PowerChartType3D.area ? latestColor : AppColors.cyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(linePath, strokePaint);
    }

    // Points par coup en mode Courbe, et point lumineux final dans les deux modes
    if (chartType == PowerChartType3D.line) {
      for (int i = 0; i < points.length; i++) {
        final ptColor = effortZoneColor(classifyEffortZone(samples[i].watts));
        canvas.drawCircle(
          points[i],
          i == points.length - 1 ? 3.2 : 2.1,
          Paint()..color = ptColor,
        );
      }
    }

    final lastPt = points.last;
    canvas.drawCircle(
      lastPt,
      5.0,
      Paint()..color = latestColor.withOpacity(0.28),
    );
    canvas.drawCircle(
      lastPt,
      2.6,
      Paint()..color = Colors.white,
    );
  }

  void _drawAxisLabel(Canvas canvas, String text, Offset anchor, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 8.5,
          fontWeight: FontWeight.w700,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(anchor.dx, anchor.dy - tp.height / 2));
  }

  double _ceilToStep(double value, double step) {
    return (value / step).ceil() * step;
  }

  double _floorToStep(double value, double step) {
    return (value / step).floor() * step;
  }

  @override
  bool shouldRepaint(covariant PowerChart3DPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.strokesWindow != strokesWindow ||
        oldDelegate.chartType != chartType ||
        oldDelegate.averageWatts != averageWatts;
  }
}
