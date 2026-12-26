/// Instantané de diagnostic BLE FTMS / SmartRow pour inspecter en direct
/// la réception et le décodage des trames brutes (0x2AD1 / 0x1236) sur un téléphone Android.
class BleFtmsDiagnosticSnapshot {
  final String protocolLabel;
  final String rawHex;
  final int length;
  final DateTime? receivedAt;
  final String? flagsHex;
  final int watts;
  final int distance;
  final double strokeRate;
  final int pace;
  final int strokeCount;
  final int packetCount;
  final int? negotiatedMtu;
  final bool notifyEnabled;
  final bool connectionPriorityHigh;
  final bool usingSyntheticDistance;
  final String? lastEvent;

  const BleFtmsDiagnosticSnapshot({
    this.protocolLabel = 'FTMS 0x2AD1',
    this.rawHex = '',
    this.length = 0,
    this.receivedAt,
    this.flagsHex,
    this.watts = 0,
    this.distance = 0,
    this.strokeRate = 0.0,
    this.pace = 0,
    this.strokeCount = 0,
    this.packetCount = 0,
    this.negotiatedMtu,
    this.notifyEnabled = false,
    this.connectionPriorityHigh = false,
    this.usingSyntheticDistance = false,
    this.lastEvent,
  });

  bool get hasPacket => packetCount > 0 && rawHex.isNotEmpty;

  String get formattedTime {
    final dt = receivedAt;
    if (dt == null) return '--:--:--';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    final ms = (dt.millisecond ~/ 100).toString();
    return '$h:$m:$s.$ms';
  }

  /// Ligne compacte pour log console ou bandeau de diagnostic.
  String formatCompactLine() {
    final mtuStr = negotiatedMtu != null ? 'MTU=$negotiatedMtu' : 'MTU=def';
    final distSuffix = usingSyntheticDistance ? 'm*' : 'm';
    final flagsPart = flagsHex != null ? ' flg=$flagsHex' : '';
    return '[$protocolLabel #$packetCount $formattedTime $mtuStr$flagsPart] '
        'len=$length hex=${rawHex.isEmpty ? "-" : rawHex} | '
        '${watts}W ${distance}$distSuffix ${strokeRate.toStringAsFixed(1)}spm';
  }

  BleFtmsDiagnosticSnapshot copyWith({
    String? protocolLabel,
    String? rawHex,
    int? length,
    DateTime? receivedAt,
    String? flagsHex,
    int? watts,
    int? distance,
    double? strokeRate,
    int? pace,
    int? strokeCount,
    int? packetCount,
    int? negotiatedMtu,
    bool? notifyEnabled,
    bool? connectionPriorityHigh,
    bool? usingSyntheticDistance,
    String? lastEvent,
  }) {
    return BleFtmsDiagnosticSnapshot(
      protocolLabel: protocolLabel ?? this.protocolLabel,
      rawHex: rawHex ?? this.rawHex,
      length: length ?? this.length,
      receivedAt: receivedAt ?? this.receivedAt,
      flagsHex: flagsHex ?? this.flagsHex,
      watts: watts ?? this.watts,
      distance: distance ?? this.distance,
      strokeRate: strokeRate ?? this.strokeRate,
      pace: pace ?? this.pace,
      strokeCount: strokeCount ?? this.strokeCount,
      packetCount: packetCount ?? this.packetCount,
      negotiatedMtu: negotiatedMtu ?? this.negotiatedMtu,
      notifyEnabled: notifyEnabled ?? this.notifyEnabled,
      connectionPriorityHigh:
          connectionPriorityHigh ?? this.connectionPriorityHigh,
      usingSyntheticDistance:
          usingSyntheticDistance ?? this.usingSyntheticDistance,
      lastEvent: lastEvent ?? this.lastEvent,
    );
  }
}
