import 'dart:typed_data';
import '../models/rowing_metrics.dart';

/// État du cycle de vie de course diffusé sur FTMS Training Status (UUID 0x2AD3)
/// afin de piloter automatiquement l'enregistrement .fit sur la montre Garmin (Mode 2).
enum FtmsRaceLifecycleState {
  waiting(0, 0x01), // FTMS Idle
  countdown(1, 0x0D), // FTMS Pre-Workout
  racing(2, 0x0F), // FTMS Manual Mode / Active
  paused(3, 0x00), // FTMS Other / Paused
  finished(4, 0x0E), // FTMS Post-Workout
  abandoned(5, 0x0E); // FTMS Post-Workout (stopped early)

  final int code;
  final int ftmsTrainingStatusByte;
  const FtmsRaceLifecycleState(this.code, this.ftmsTrainingStatusByte);

  static FtmsRaceLifecycleState fromCode(int code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return FtmsRaceLifecycleState.waiting;
  }
}

/// Charge utile décodée de la caractéristique FTMS Training Status (0x2AD3).
class FtmsTrainingStatusFrame {
  final FtmsRaceLifecycleState lifecycleState;
  final int targetDistance;
  final int rank;

  const FtmsTrainingStatusFrame({
    required this.lifecycleState,
    this.targetDistance = 0,
    this.rank = 0,
  });
}

/// Encodeur binaire Bluetooth SIG FTMS Rower Data (UUID 0x2AD1) & Training Status (UUID 0x2AD3).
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

  /// Longueur exacte de la trame Training Status / Cycle de vie (0x2AD3).
  static const int trainingStatusFrameLength = 6;

  /// Signature binaire diffusée en Service Data (0x1826) et Manufacturer Data (0xFFFF)
  /// pour identifier sans ambiguïté le broadcast Flutter RowerRace face à un rameur FTMS physique.
  static const List<int> rowerraceAdvertisingSignature = <int>[0x52, 0x52, 0x01]; // "RR" + v1

  /// Encode l'état du cycle de vie de course RowerRace sur FTMS Training Status (0x2AD3).
  /// Format compact (6 octets <= 20 octets MTU Garmin CIQ) :
  /// - Byte 0 : Flags FTMS 0x2AD3 = 0x00 (pas de chaîne UTF-8)
  /// - Byte 1 : Standard Bluetooth SIG Training Status
  /// - Byte 2 : Code cycle de vie RowerRace (0=waiting, 1=countdown, 2=racing, 3=paused, 4=finished, 5=abandoned)
  /// - Bytes 3..4 : Distance cible de la course en mètres (uint16 LE, 0 si libre)
  /// - Byte 5 : Rang courant en course (uint8, 0 si N/A ou solo)
  static Uint8List encodeTrainingStatus({
    required FtmsRaceLifecycleState lifecycleState,
    int targetDistance = 0,
    int rank = 0,
  }) {
    final data = ByteData(trainingStatusFrameLength);
    data.setUint8(0, 0x00);
    data.setUint8(1, lifecycleState.ftmsTrainingStatusByte);
    data.setUint8(2, lifecycleState.code);
    data.setUint16(3, targetDistance.clamp(0, 0xFFFF), Endian.little);
    data.setUint8(5, rank.clamp(0, 255));
    return data.buffer.asUint8List();
  }

  /// Décode une trame FTMS Training Status (0x2AD3) RowerRace.
  static FtmsTrainingStatusFrame decodeTrainingStatus(Uint8List bytes) {
    if (bytes.length < 3) {
      return const FtmsTrainingStatusFrame(
        lifecycleState: FtmsRaceLifecycleState.waiting,
      );
    }
    final data = ByteData.sublistView(bytes);
    final lifecycle = FtmsRaceLifecycleState.fromCode(data.getUint8(2));
    final targetDist = bytes.length >= 5 ? data.getUint16(3, Endian.little) : 0;
    final rank = bytes.length >= 6 ? data.getUint8(5) : 0;
    return FtmsTrainingStatusFrame(
      lifecycleState: lifecycle,
      targetDistance: targetDist,
      rank: rank,
    );
  }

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
