import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../ble/models/rowing_metrics.dart';
import '../models/metric_trend_tracker.dart';

/// Carte unifiée appliquant la loi de proximité :
/// regroupe Cadence (SPM) · Puissance (Watts) · Allure (/500m) dans un seul bloc
/// avec typographie agrandie et indicateurs de tendance simples (flèches + zone).
class LiveEffortTrioCard extends ConsumerStatefulWidget {
  final RowingMetrics metrics;
  final bool compact;

  const LiveEffortTrioCard({
    super.key,
    required this.metrics,
    this.compact = false,
  });

  @override
  ConsumerState<LiveEffortTrioCard> createState() => _LiveEffortTrioCardState();
}

class _LiveEffortTrioCardState extends ConsumerState<LiveEffortTrioCard> {
  final MetricTrendTracker _tracker = MetricTrendTracker();

  @override
  void didUpdateWidget(covariant LiveEffortTrioCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.metrics.instantPower != oldWidget.metrics.instantPower ||
        widget.metrics.strokeRate != oldWidget.metrics.strokeRate ||
        widget.metrics.instantPace != oldWidget.metrics.instantPace) {
      _tracker.addSample(
        watts: widget.metrics.instantPower,
        spm: widget.metrics.strokeRate,
        paceSec: widget.metrics.instantPace,
      );
    }
  }

  String _formatPace(int sec) {
    if (sec <= 0 || sec >= 600) return '--:--';
    return '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);

    final eval = _tracker.evaluate(
      currentWatts: widget.metrics.instantPower,
      currentSpm: widget.metrics.strokeRate,
      currentPaceSec: widget.metrics.instantPace,
    );
    final zoneColor = effortZoneColor(eval.zone);
    final zoneLabel = effortZoneCode(eval.zone);

    final spmStr = widget.metrics.strokeRate > 0
        ? widget.metrics.strokeRate.toStringAsFixed(0)
        : '--';
    final wattsStr = widget.metrics.instantPower > 0
        ? '${widget.metrics.instantPower}'
        : '--';
    final paceStr = _formatPace(widget.metrics.instantPace);

    final valueSize = widget.compact ? 21.0 : 25.0;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 12 : 16,
        vertical: widget.compact ? 7 : 10,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF070F1F).withOpacity(0.78),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: zoneColor.withOpacity(0.65),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: zoneColor.withOpacity(0.18),
            blurRadius: 14,
          ),
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 12,
          ),
        ],
      ),
      child: Row(
        children: [
          // Pastille zone d'intensité simple
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: BoxDecoration(
              color: zoneColor.withOpacity(0.18),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: zoneColor.withOpacity(0.7)),
            ),
            child: Text(
              zoneLabel,
              style: TextStyle(
                color: zoneColor,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _TrioMetricCell(
              label: 'SPM',
              value: spmStr,
              unit: '',
              valueColor: Colors.white,
              valueSize: valueSize,
              trend: eval.spmTrend,
            ),
          ),
          _verticalSeparator(),
          Expanded(
            child: _TrioMetricCell(
              label: i18n.t('race_3d_metric_power'),
              value: wattsStr,
              unit: 'W',
              valueColor: AppColors.cyan,
              valueSize: valueSize,
              trend: eval.wattsTrend,
            ),
          ),
          _verticalSeparator(),
          Expanded(
            flex: 2,
            child: _TrioMetricCell(
              label: '/500M',
              value: paceStr,
              unit: '',
              valueColor: AppColors.yellow,
              valueSize: valueSize,
              trend: eval.paceTrend,
            ),
          ),
        ],
      ),
    );
  }

  Widget _verticalSeparator() {
    return Container(
      width: 1,
      height: 30,
      color: Colors.white12,
      margin: const EdgeInsets.symmetric(horizontal: 8),
    );
  }
}

class _TrioMetricCell extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color valueColor;
  final double valueSize;
  final MetricTrend trend;

  const _TrioMetricCell({
    required this.label,
    required this.value,
    required this.unit,
    required this.valueColor,
    required this.valueSize,
    required this.trend,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 1),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                value,
                style: TextStyle(
                  color: valueColor,
                  fontSize: valueSize,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                  height: 1.05,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (unit.isNotEmpty) ...[
              const SizedBox(width: 2),
              Text(
                unit,
                style: TextStyle(
                  color: valueColor.withOpacity(0.78),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
            const SizedBox(width: 4),
            _TrendArrow(trend: trend),
          ],
        ),
      ],
    );
  }
}

class _TrendArrow extends StatelessWidget {
  final MetricTrend trend;

  const _TrendArrow({required this.trend});

  @override
  Widget build(BuildContext context) {
    switch (trend) {
      case MetricTrend.up:
        return const Icon(
          Icons.arrow_upward_rounded,
          color: Color(0xFF22C55E),
          size: 15,
        );
      case MetricTrend.down:
        return const Icon(
          Icons.arrow_downward_rounded,
          color: Color(0xFFF97316),
          size: 15,
        );
      case MetricTrend.stable:
        return const Icon(
          Icons.remove_rounded,
          color: Colors.white30,
          size: 13,
        );
    }
  }
}
