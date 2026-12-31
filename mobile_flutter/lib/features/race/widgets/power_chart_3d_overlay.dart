import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/models/rowing_metrics.dart';
import '../models/metric_trend_tracker.dart';
import '../models/regatta_preferences.dart';
import '../models/stroke_power_tracker.dart';

/// Couleur signature de chaque métrique éligible au graphique 3D
/// (cohérente avec les couleurs du HUD 3D).
Color chart3DMetricColor(RegattaMetricKey metric) {
  switch (metric) {
    case RegattaMetricKey.power:
      return AppColors.cyan;
    case RegattaMetricKey.pace:
      return AppColors.yellow;
    case RegattaMetricKey.spm:
      return AppColors.green;
    case RegattaMetricKey.heartRate:
      return Colors.pinkAccent;
    default:
      return AppColors.cyan;
  }
}

/// Indique si la métrique utilise un axe Y inversé (plus petit = plus rapide = plus haut).
bool isChart3DMetricInverted(RegattaMetricKey metric) =>
    metric == RegattaMetricKey.pace;

/// Formate une valeur d'axe/résumé selon la métrique.
String formatChart3DMetricValue(RegattaMetricKey metric, double? value) {
  if (value == null || value <= 0) return '--';
  switch (metric) {
    case RegattaMetricKey.power:
      return '${value.round()}W';
    case RegattaMetricKey.pace:
      final sec = value.round();
      if (sec <= 0 || sec >= 600) return '--';
      return '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
    case RegattaMetricKey.spm:
      return value.toStringAsFixed(0);
    case RegattaMetricKey.heartRate:
      return '${value.round()}';
    default:
      return value.toStringAsFixed(0);
  }
}

/// Formate une valeur compacte pour l'axe Y (sans unité superflue sur les bords).
String formatChart3DAxisTick(RegattaMetricKey metric, double value) {
  switch (metric) {
    case RegattaMetricKey.power:
      return '${value.round()}';
    case RegattaMetricKey.pace:
      final sec = value.round().clamp(1, 599);
      return '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
    case RegattaMetricKey.spm:
      return '${value.round()}';
    case RegattaMetricKey.heartRate:
      return '${value.round()}';
    default:
      return '${value.round()}';
  }
}

/// Popup unique de suivi des métriques instantanées coup par coup dans la vue 3D
/// (Puissance, Allure /500m, Cadence SPM, Cardio BPM — individuel ou cumulé).
/// Affiché à droite juste au-dessus du HUD inférieur sur une largeur compacte (36 %)
/// avec un fond semi-transparent pour garder le rameur et le plan d'eau visibles.
class PowerChart3DOverlay extends ConsumerWidget {
  final List<StrokePowerSample> samples;
  final RowingMetrics liveMetrics;
  final List<RegattaMetricKey> activeMetrics;
  final Map<RegattaMetricKey, double?> windowAverages;
  final int strokesWindow;
  final PowerChartType3D chartType;
  final double width;
  final double height;
  final ValueChanged<RegattaMetricKey> onToggleMetric;
  final VoidCallback onCycleScale;
  final VoidCallback onCycleChartType;
  final VoidCallback onClose;

  const PowerChart3DOverlay({
    super.key,
    required this.samples,
    required this.liveMetrics,
    required this.activeMetrics,
    required this.windowAverages,
    required this.strokesWindow,
    required this.chartType,
    required this.width,
    required this.height,
    required this.onToggleMetric,
    required this.onCycleScale,
    required this.onCycleChartType,
    required this.onClose,
  });

  double? _liveValueFor(RegattaMetricKey metric) {
    switch (metric) {
      case RegattaMetricKey.power:
        if (liveMetrics.instantPower > 0) {
          return liveMetrics.instantPower.toDouble();
        }
        break;
      case RegattaMetricKey.pace:
        if (liveMetrics.instantPace > 0 && liveMetrics.instantPace < 600) {
          return liveMetrics.instantPace.toDouble();
        }
        break;
      case RegattaMetricKey.spm:
        if (liveMetrics.strokeRate > 0) {
          return liveMetrics.strokeRate;
        }
        break;
      case RegattaMetricKey.heartRate:
        if (liveMetrics.heartRate > 0) {
          return liveMetrics.heartRate.toDouble();
        }
        break;
      default:
        break;
    }
    for (int i = samples.length - 1; i >= 0; i--) {
      final v = samples[i].valueForMetric(metric);
      if (v != null) return v;
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final normalizedMetrics =
        RegattaPreferences.normalizeChart3DMetrics(activeMetrics);
    final primaryMetric = normalizedMetrics.first;

    final Color borderAccent;
    if (normalizedMetrics.length == 1 &&
        primaryMetric == RegattaMetricKey.power &&
        (_liveValueFor(RegattaMetricKey.power) ?? 0) > 0) {
      borderAccent = effortZoneColor(
        classifyEffortZone(_liveValueFor(RegattaMetricKey.power)!.round()),
      );
    } else {
      borderAccent = chart3DMetricColor(primaryMetric);
    }

    final hasAnyDrawableSample = samples.any(
      (s) => normalizedMetrics.any((m) => s.valueForMetric(m) != null),
    );

    return Container(
      key: const Key('power_chart_3d_popup'),
      width: width,
      height: height,
      padding: const EdgeInsets.fromLTRB(7, 4, 7, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF070F1F).withOpacity(0.56),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: borderAccent.withOpacity(0.45),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.28),
            blurRadius: 10,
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
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < chart3DSupportedMetrics.length; i++) ...[
                          if (i > 0) const SizedBox(width: 3),
                          _MetricSeriesChip(
                            key: Key(
                              'power_chart_3d_metric_${chart3DSupportedMetrics[i].name}',
                            ),
                            metric: chart3DSupportedMetrics[i],
                            active: normalizedMetrics
                                .contains(chart3DSupportedMetrics[i]),
                            valueText: formatChart3DMetricValue(
                              chart3DSupportedMetrics[i],
                              _liveValueFor(chart3DSupportedMetrics[i]),
                            ),
                            tooltip: _metricTooltip(
                              chart3DSupportedMetrics[i],
                              i18n,
                            ),
                            onTap: () =>
                                onToggleMetric(chart3DSupportedMetrics[i]),
                          ),
                        ],
                        if (normalizedMetrics.length == 1 &&
                            windowAverages[primaryMetric] != null) ...[
                          const SizedBox(width: 5),
                          Text(
                            '${i18n.t('race_3d_power_chart_avg')} ${formatChart3DMetricValue(primaryMetric, windowAverages[primaryMetric])}',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 9.0,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                _CompactChartChip(
                  key: const Key('power_chart_3d_scale_btn'),
                  icon: Icons.straighten_rounded,
                  label:
                      '$strokesWindow ${i18n.t('race_3d_power_chart_strokes_short')}',
                  tooltip: i18n.t('race_3d_power_chart_scale_tooltip'),
                  onTap: onCycleScale,
                ),
                const SizedBox(width: 3),
                _CompactChartChip(
                  key: const Key('power_chart_3d_type_btn'),
                  icon: _chartTypeIcon(chartType),
                  label: _chartTypeLabel(chartType, i18n),
                  tooltip: i18n.t('race_3d_power_chart_type_tooltip'),
                  onTap: onCycleChartType,
                ),
                const SizedBox(width: 2),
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
            child: !hasAnyDrawableSample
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
                        activeMetrics: normalizedMetrics,
                        strokesWindow: strokesWindow,
                        chartType: chartType,
                        windowAverages: windowAverages,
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

  static String _metricTooltip(RegattaMetricKey metric, I18nNotifier i18n) {
    switch (metric) {
      case RegattaMetricKey.power:
        return i18n.t('race_3d_power_chart_toggle');
      case RegattaMetricKey.pace:
        return i18n.t('race_3d_chart_toggle_pace');
      case RegattaMetricKey.spm:
        return i18n.t('race_3d_chart_toggle_spm');
      case RegattaMetricKey.heartRate:
        return i18n.t('race_3d_chart_toggle_hr');
      default:
        return i18n.t('race_3d_power_chart_toggle');
    }
  }
}

class _MetricSeriesChip extends StatelessWidget {
  final RegattaMetricKey metric;
  final bool active;
  final String valueText;
  final String tooltip;
  final VoidCallback onTap;

  const _MetricSeriesChip({
    super.key,
    required this.metric,
    required this.active,
    required this.valueText,
    required this.tooltip,
    required this.onTap,
  });

  IconData _iconFor(RegattaMetricKey m) {
    switch (m) {
      case RegattaMetricKey.power:
        return Icons.bolt_rounded;
      case RegattaMetricKey.pace:
        return Icons.timer_outlined;
      case RegattaMetricKey.spm:
        return Icons.rowing_rounded;
      case RegattaMetricKey.heartRate:
        return Icons.favorite_rounded;
      default:
        return Icons.show_chart_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = chart3DMetricColor(metric);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: active ? 4.5 : 3.5,
              vertical: 1.5,
            ),
            decoration: BoxDecoration(
              color: active
                  ? color.withOpacity(0.20)
                  : Colors.white.withOpacity(0.06),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: active ? color.withOpacity(0.85) : Colors.white24,
                width: 0.85,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _iconFor(metric),
                  color: active ? color : Colors.white38,
                  size: 11,
                ),
                if (active) ...[
                  const SizedBox(width: 2),
                  Text(
                    valueText,
                    style: TextStyle(
                      color: color,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      fontFamily: 'monospace',
                      height: 1.05,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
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

class _SeriesYRange {
  /// Valeur affichée en bas du graphique (norm = 0.0).
  /// Pour l'allure inversée, c'est l'allure la plus lente (secondes élevées).
  final double bottomValue;

  /// Valeur affichée en haut du graphique (norm = 1.0).
  /// Pour l'allure inversée, c'est l'allure la plus rapide (secondes faibles).
  final double topValue;

  const _SeriesYRange({
    required this.bottomValue,
    required this.topValue,
  });

  double get midValue => (bottomValue + topValue) / 2.0;
}

/// Peintre haute performance (60 FPS) pour le diagramme mono- ou multi-séries
/// (Puissance, Allure /500m inversée, Cadence SPM, Cardio BPM) par coup de rame.
class PowerChart3DPainter extends CustomPainter {
  final List<StrokePowerSample> samples;
  final List<RegattaMetricKey> activeMetrics;
  final int strokesWindow;
  final PowerChartType3D chartType;
  final Map<RegattaMetricKey, double?> windowAverages;

  const PowerChart3DPainter({
    required this.samples,
    required this.activeMetrics,
    required this.strokesWindow,
    required this.chartType,
    this.windowAverages = const {},
  });

  /// Calcule la position verticale normalisée [0.0 = bas, 1.0 = haut] pour [value].
  /// Pour [RegattaMetricKey.pace] (axe inversé), une allure plus rapide (plus
  /// petite en secondes) donne une hauteur normalisée plus élevée.
  static double normalizedHeightForValue({
    required RegattaMetricKey metric,
    required double value,
    required double bottomValue,
    required double topValue,
  }) {
    final denom = topValue - bottomValue;
    if (denom.abs() < 1e-6) return 0.5;
    return ((value - bottomValue) / denom).clamp(0.0, 1.0);
  }

  _SeriesYRange _computeRange(
    RegattaMetricKey metric,
    List<double> values, {
    required bool asBars,
    double? avgValue,
  }) {
    double minVal = values.first;
    double maxVal = values.first;
    for (final v in values) {
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }
    if (avgValue != null && avgValue > 0) {
      if (avgValue < minVal) minVal = avgValue;
      if (avgValue > maxVal) maxVal = avgValue;
    }

    switch (metric) {
      case RegattaMetricKey.pace:
        // Axe inversé : topValue = rapide (min sec), bottomValue = lent (max sec)
        final fastBound = math.max(60.0, _floorToStep(minVal - 5.0, 5.0));
        final rawSlow = _ceilToStep(maxVal + 5.0, 5.0);
        final slowBound = math.max(fastBound + 20.0, rawSlow);
        return _SeriesYRange(bottomValue: slowBound, topValue: fastBound);

      case RegattaMetricKey.power:
        final top = _ceilToStep(math.max(150.0, maxVal * 1.12), 50.0);
        final bottom = asBars
            ? 0.0
            : (minVal > 75 && (maxVal - minVal) < top * 0.65
                ? math.max(0.0, _floorToStep(minVal - 25.0, 50.0))
                : 0.0);
        return _SeriesYRange(bottomValue: bottom, topValue: math.max(bottom + 50.0, top));

      case RegattaMetricKey.spm:
        final top = _ceilToStep(math.max(30.0, maxVal + 3.0), 4.0);
        final bottom = asBars
            ? 0.0
            : math.max(0.0, _floorToStep(minVal - 4.0, 4.0));
        return _SeriesYRange(bottomValue: bottom, topValue: math.max(bottom + 12.0, top));

      case RegattaMetricKey.heartRate:
        final top = _ceilToStep(math.max(140.0, maxVal + 8.0), 10.0);
        final bottom = asBars
            ? math.max(0.0, _floorToStep(math.min(80.0, minVal - 15.0), 10.0))
            : math.max(0.0, _floorToStep(minVal - 10.0, 10.0));
        return _SeriesYRange(bottomValue: bottom, topValue: math.max(bottom + 20.0, top));

      default:
        final top = math.max(minVal + 10.0, maxVal * 1.1);
        return _SeriesYRange(bottomValue: 0.0, topValue: top);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || activeMetrics.isEmpty || size.width <= 16 || size.height <= 8) {
      return;
    }

    // Prépare uniquement les séries qui ont au moins un point exploitable
    final drawableSeries = <({
      RegattaMetricKey metric,
      List<(int index, double value)> points,
      _SeriesYRange range,
      double? avg,
    })>[];

    for (int sIdx = 0; sIdx < activeMetrics.length; sIdx++) {
      final metric = activeMetrics[sIdx];
      final indexedPoints = <(int, double)>[];
      for (int i = 0; i < samples.length; i++) {
        final v = samples[i].valueForMetric(metric);
        if (v != null) {
          indexedPoints.add((i, v));
        }
      }
      if (indexedPoints.isEmpty) continue;
      final isPrimaryBar = sIdx == 0 && chartType == PowerChartType3D.bars;
      final avg = windowAverages[metric];
      final range = _computeRange(
        metric,
        indexedPoints.map((e) => e.$2).toList(),
        asBars: isPrimaryBar,
        avgValue: activeMetrics.length == 1 ? avg : null,
      );
      drawableSeries.add((
        metric: metric,
        points: indexedPoints,
        range: range,
        avg: avg,
      ));
    }

    if (drawableSeries.isEmpty) return;

    final bool isMultiSeries = drawableSeries.length > 1;
    final bool showLeftAxis = drawableSeries.length == 2;
    const double rightAxisWidth = 34.0;
    final double leftAxisWidth = showLeftAxis ? 34.0 : 2.0;
    const double topPad = 4.0;
    const double bottomPad = 3.0;

    final chartRect = Rect.fromLTWH(
      leftAxisWidth,
      topPad,
      math.max(12.0, size.width - leftAxisWidth - rightAxisWidth - 2.0),
      math.max(10.0, size.height - topPad - bottomPad),
    );

    // 1. Grille horizontale discrète + axe Y droit (série principale)
    final primary = drawableSeries.first;
    final gridPaint = Paint()
      ..color = Colors.white.withOpacity(0.11)
      ..strokeWidth = 0.8;

    final primaryAxisColor = isMultiSeries
        ? chart3DMetricColor(primary.metric).withOpacity(0.85)
        : Colors.white54;

    final rightTicks = <(double normY, String label)>[
      (1.0, formatChart3DAxisTick(primary.metric, primary.range.topValue)),
      (0.5, formatChart3DAxisTick(primary.metric, primary.range.midValue)),
      (0.0, formatChart3DAxisTick(primary.metric, primary.range.bottomValue)),
    ];

    for (final tick in rightTicks) {
      final y = chartRect.bottom - tick.$1 * chartRect.height;
      canvas.drawLine(
        Offset(chartRect.left, y),
        Offset(chartRect.right, y),
        gridPaint,
      );
      _drawAxisLabel(
        canvas,
        tick.$2,
        Offset(chartRect.right + 4, y),
        primaryAxisColor,
      );
    }

    // Axe Y gauche dédié uniquement quand exactement 2 séries sont cumulées
    if (showLeftAxis) {
      final secondary = drawableSeries[1];
      final secColor = chart3DMetricColor(secondary.metric).withOpacity(0.85);
      final leftTicks = <(double normY, String label)>[
        (1.0, formatChart3DAxisTick(secondary.metric, secondary.range.topValue)),
        (0.5, formatChart3DAxisTick(secondary.metric, secondary.range.midValue)),
        (0.0, formatChart3DAxisTick(secondary.metric, secondary.range.bottomValue)),
      ];
      for (final tick in leftTicks) {
        final y = chartRect.bottom - tick.$1 * chartRect.height;
        _drawAxisLabel(
          canvas,
          tick.$2,
          Offset(chartRect.left - 4, y),
          secColor,
          alignRight: true,
        );
      }
    }

    // 2. Ligne pointillée de moyenne en mode mono-série (pour garder la lisibilité en cumul)
    if (!isMultiSeries && primary.avg != null && primary.avg! > 0) {
      final normAvg = normalizedHeightForValue(
        metric: primary.metric,
        value: primary.avg!,
        bottomValue: primary.range.bottomValue,
        topValue: primary.range.topValue,
      );
      final avgY = chartRect.bottom - normAvg * chartRect.height;
      final dashPaint = Paint()
        ..color = Colors.white.withOpacity(0.45)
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

    // 3. Rendu de chaque série :
    //    - Série principale : suit chartType (area / bars / line)
    //    - Séries cumulées (index >= 1) : courbes nettes superposées pour lisibilité maximale
    for (int sIdx = 0; sIdx < drawableSeries.length; sIdx++) {
      final series = drawableSeries[sIdx];
      final bool isPrimary = sIdx == 0;
      final bool usePowerZoneColors =
          !isMultiSeries && series.metric == RegattaMetricKey.power;
      final baseColor = chart3DMetricColor(series.metric);

      double yForVal(double v) {
        final norm = normalizedHeightForValue(
          metric: series.metric,
          value: v,
          bottomValue: series.range.bottomValue,
          topValue: series.range.topValue,
        );
        return chartRect.bottom - norm * chartRect.height;
      }

      if (isPrimary && chartType == PowerChartType3D.bars) {
        _paintBars(
          canvas,
          chartRect,
          slots,
          series.points,
          yForVal,
          baseColor: baseColor,
          usePowerZoneColors: usePowerZoneColors,
          multiSeriesBackground: isMultiSeries,
        );
      } else {
        final bool fillArea = isPrimary && chartType == PowerChartType3D.area;
        final bool showStrokeDots =
            chartType == PowerChartType3D.line && drawableSeries.length <= 2;
        _paintLineOrArea(
          canvas,
          chartRect,
          slots,
          series.points,
          yForVal,
          baseColor: baseColor,
          usePowerZoneColors: usePowerZoneColors,
          fillArea: fillArea,
          areaTopOpacity: isMultiSeries ? 0.22 : 0.42,
          showStrokeDots: showStrokeDots,
          strokeWidth: isPrimary ? 1.9 : 1.75,
        );
      }
    }
  }

  void _paintBars(
    Canvas canvas,
    Rect chartRect,
    int slots,
    List<(int index, double value)> indexedPoints,
    double Function(double) yForVal, {
    required Color baseColor,
    required bool usePowerZoneColors,
    required bool multiSeriesBackground,
  }) {
    final slotWidth = chartRect.width / slots;
    final barWidth = math.max(2.0, slotWidth * 0.70);
    final gap = (slotWidth - barWidth) / 2.0;

    for (int i = 0; i < indexedPoints.length; i++) {
      final (slotIdx, value) = indexedPoints[i];
      final x = chartRect.left + slotIdx * slotWidth + gap;
      final topY = yForVal(value);
      final barHeight = math.max(2.0, chartRect.bottom - topY);
      final isLatest = i == indexedPoints.length - 1;
      final barColor = usePowerZoneColors
          ? effortZoneColor(classifyEffortZone(value.round()))
          : baseColor;

      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, topY, barWidth, barHeight),
        topLeft: const Radius.circular(2.5),
        topRight: const Radius.circular(2.5),
      );

      final opacity = multiSeriesBackground
          ? (isLatest ? 0.68 : 0.45)
          : (isLatest ? 0.98 : 0.76);
      canvas.drawRRect(rect, Paint()..color = barColor.withOpacity(opacity));

      if (isLatest && !multiSeriesBackground) {
        canvas.drawRRect(
          rect,
          Paint()
            ..color = Colors.white.withOpacity(0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9,
        );
      }
    }
  }

  void _paintLineOrArea(
    Canvas canvas,
    Rect chartRect,
    int slots,
    List<(int index, double value)> indexedPoints,
    double Function(double) yForVal, {
    required Color baseColor,
    required bool usePowerZoneColors,
    required bool fillArea,
    required double areaTopOpacity,
    required bool showStrokeDots,
    required double strokeWidth,
  }) {
    final points = <Offset>[];
    final denom = math.max(1, slots - 1);
    for (final (slotIdx, value) in indexedPoints) {
      final x = slots == 1
          ? chartRect.left + chartRect.width / 2
          : chartRect.left + (slotIdx / denom) * chartRect.width;
      points.add(Offset(x, yForVal(value)));
    }

    final latestColor = usePowerZoneColors
        ? effortZoneColor(classifyEffortZone(indexedPoints.last.$2.round()))
        : baseColor;

    if (points.length >= 2) {
      final linePath = Path()..moveTo(points.first.dx, points.first.dy);
      for (int i = 1; i < points.length; i++) {
        linePath.lineTo(points[i].dx, points[i].dy);
      }

      if (fillArea) {
        final areaPath = Path.from(linePath)
          ..lineTo(points.last.dx, chartRect.bottom)
          ..lineTo(points.first.dx, chartRect.bottom)
          ..close();

        final areaPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              latestColor.withOpacity(areaTopOpacity),
              baseColor.withOpacity(0.03),
            ],
          ).createShader(chartRect);
        canvas.drawPath(areaPath, areaPaint);
      }

      final strokePaint = Paint()
        ..color = latestColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(linePath, strokePaint);
    }

    if (showStrokeDots) {
      for (int i = 0; i < points.length; i++) {
        final ptColor = usePowerZoneColors
            ? effortZoneColor(classifyEffortZone(indexedPoints[i].$2.round()))
            : baseColor;
        canvas.drawCircle(
          points[i],
          i == points.length - 1 ? 3.0 : 2.0,
          Paint()..color = ptColor,
        );
      }
    }

    final lastPt = points.last;
    canvas.drawCircle(
      lastPt,
      4.8,
      Paint()..color = latestColor.withOpacity(0.30),
    );
    canvas.drawCircle(
      lastPt,
      2.4,
      Paint()..color = Colors.white,
    );
  }

  void _drawAxisLabel(
    Canvas canvas,
    String text,
    Offset anchor,
    Color color, {
    bool alignRight = false,
  }) {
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
    final dx = alignRight ? anchor.dx - tp.width : anchor.dx;
    tp.paint(canvas, Offset(dx, anchor.dy - tp.height / 2));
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
        oldDelegate.activeMetrics != activeMetrics ||
        oldDelegate.strokesWindow != strokesWindow ||
        oldDelegate.chartType != chartType ||
        oldDelegate.windowAverages != windowAverages;
  }
}
