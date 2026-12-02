import 'dart:typed_data';
import '../models/rowing_metrics.dart';

/// Encodeur binaire Bluetooth SIG FTMS Rower Data (UUID 0x2AD1).
///
/// Génère une trame compacte de 19 octets compatible avec le MTU BLE par défaut
/// de 23 octets (20 octets de payload utile) des montres Garmin Connect IQ.
class BleFtmsEncoder {
  /// Flags FTMS 0x2AD1 :
  /// - Bit 0 = 0 (More Data = 0 : Stroke Rate + Stroke Count présents)
  /// - Bit 1 (0x0002) : Average Stroke Rate
  /// - Bit 2 (0x0004) : Total Distance (uint24, mètres)
  /// - Bit 3 (0x0008) : Instantaneous Pace (uint16, s/500m)
  /// - Bit 4 (0x0010) : Average Pace (uint16, s/500m)
  /// - Bit 5 (0x0020) : Instantaneous Power (sint16, Watts)
  /// - Bit 6 (0x0040) : Average Power (sint16, Watts)
  /// - Bit 11 (0x0800) : Elapsed Time (uint16, secondes)
  static const int defaultFlags = 0x087E;

  /// Longueur exacte de la trame générée (octets).
  static const int frameLength = 19;

  /// Encode [metrics] en trame binaire FTMS Rower Data (0x2AD1).
  static Uint8List encodeRowerData(RowingMetrics metrics) {
    final data = ByteData(frameLength);
    int offset = 0;

    // Flags (uint16 LE)
    data.setUint16(offset, defaultFlags, Endian.little);
    offset += 2;

    // Bit 0 = 0 : Stroke Rate (uint8, 0.5 spm) + Stroke Count (uint16 LE)
    final spmHalf = (metrics.strokeRate * 2.0).round().clamp(0, 255);
    data.setUint8(offset, spmHalf);
    offset += 1;

    final strokes = metrics.strokeCount.clamp(0, 0xFFFF);
    data.setUint16(offset, strokes, Endian.little);
    offset += 2;

    // Bit 1 : Average Stroke Rate (uint8, 0.5 spm)
    final avgSpmHalf = (metrics.avgStrokeRate * 2.0).round().clamp(0, 255);
    data.setUint8(offset, avgSpmHalf);
    offset += 1;

    // Bit 2 : Total Distance (uint24 LE, mètres)
    final distance = metrics.totalDistance.clamp(0, 0xFFFFFF);
    data.setUint8(offset, distance & 0xFF);
    data.setUint8(offset + 1, (distance >> 8) & 0xFF);
    data.setUint8(offset + 2, (distance >> 16) & 0xFF);
    offset += 3;

    // Bit 3 : Instantaneous Pace (uint16 LE, s/500m, 0xFFFF si indisponible)
    final pace = metrics.instantPace > 0 ? metrics.instantPace.clamp(1, 0xFFFE) : 0xFFFF;
    data.setUint16(offset, pace, Endian.little);
    offset += 2;

    // Bit 4 : Average Pace (uint16 LE, s/500m, 0xFFFF si indisponible)
    final avgPace = metrics.avgPace > 0 ? metrics.avgPace.clamp(1, 0xFFFE) : 0xFFFF;
    data.setUint16(offset, avgPace, Endian.little);
    offset += 2;

    // Bit 5 : Instantaneous Power (sint16 LE, Watts)
    final power = metrics.instantPower.clamp(-32768, 32767);
    data.setInt16(offset, power, Endian.little);
    offset += 2;

    // Bit 6 : Average Power (sint16 LE, Watts)
    final avgPower = metrics.avgPower.clamp(-32768, 32767);
    data.setInt16(offset, avgPower, Endian.little);
    offset += 2;

    // Bit 11 : Elapsed Time (uint16 LE, secondes)
    final elapsed = metrics.elapsedTime.clamp(0, 0xFFFF);
    data.setUint16(offset, elapsed, Endian.little);

    return data.buffer.asUint8List();
  }
}
