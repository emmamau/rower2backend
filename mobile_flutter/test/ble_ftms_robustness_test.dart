import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/models/ble_ftms_diagnostic.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_decoder.dart';
import 'package:rower_race_mobile/features/ble/services/rowing_metrics_stabilizer.dart';

void main() {
  group('FTMS 0x2AD1 Robustness & Partial Metrics', () {
    test('Trame tronquée au milieu du bloc Expended Energy ne désaligne pas HR/ElapsedTime', () {
      final decoder = BleFtmsDecoder();
      // Flags: Bit 0 = 0 (SPM+Strokes: 3B), Bit 2 = 1 (Distance: 3B),
      // Bit 5 = 1 (Power: 2B), Bit 8 = 1 (Expended Energy: 5B), Bit 9 = 1 (HR: 1B)
      // Total attendu = 2 + 3 + 3 + 2 + 5 + 1 = 16 octets.
      // On simule une trame tronquée à 13 octets (seulement 3 octets sur les 5 d'Expended Energy).
      const flags = 0x0004 | 0x0020 | 0x0100 | 0x0200; // 0x0324
      final truncatedBytes = <int>[
        flags & 0xFF,
        (flags >> 8) & 0xFF,
        52, // 26.0 SPM
        0x0A, 0x00, // 10 strokes
        0x64, 0x00, 0x00, // 100m
        0xC8, 0x00, // 200W
        0x14, 0x00, // 20 kcal (Total Energy)
        0x77, // octet tronqué d'Energy Per Hour -> NE DOIT PAS être lu comme HR = 119 bpm !
      ];

      final m = decoder.decode(truncatedBytes, const RowingMetrics(heartRate: 145), 1000);
      expect(m.strokeRate, equals(26.0));
      expect(m.instantPower, equals(200));
      expect(m.calories, equals(20));
      expect(m.heartRate, equals(145)); // Préservé, non écrasé par 0x77
    });

    test('Rameur FTMS sans Total Distance (watts seuls) : distance synthétique progresse', () {
      final decoder = BleFtmsDecoder();
      // Flags: Bit 0 = 1 (More Data, pas de SPM/strokes), Bit 5 = 1 (Power uniquement)
      const flags = 0x0001 | 0x0020; // 0x0021
      final frame = <int>[
        flags & 0xFF,
        (flags >> 8) & 0xFF,
        0xDC, 0x00, // 220 W -> ~4.28 m/s
      ];

      final m1 = decoder.decode(frame, const RowingMetrics(), 1000);
      expect(m1.instantPower, equals(220));
      expect(m1.isMoving, isTrue);

      final m2 = decoder.decode(frame, m1, 2000); // +1.0s -> ~4.28m
      expect(decoder.isUsingSyntheticDistance, isTrue);
      expect(m2.totalDistance, greaterThanOrEqualTo(4));
      expect(m2.isMoving, isTrue);

      final m3 = decoder.decode(frame, m2, 3000); // +1.0s -> ~8.56m
      expect(m3.totalDistance, greaterThan(m2.totalDistance));
    });

    test('Distance native FTMS reprend immédiatement la priorité dès qu\'elle progresse', () {
      final decoder = BleFtmsDecoder();
      // 1. Paquet watts seuls
      const wattsOnlyFlags = 0x0001 | 0x0020;
      final wFrame = <int>[wattsOnlyFlags & 0xFF, 0x00, 0xC8, 0x00]; // 200W
      final m1 = decoder.decode(wFrame, const RowingMetrics(), 1000);
      final m2 = decoder.decode(wFrame, m1, 2000);
      expect(decoder.isUsingSyntheticDistance, isTrue);
      expect(m2.totalDistance, greaterThan(0));

      // 2. Paquet avec distance native (Bit 2 = 1)
      const distFlags = 0x0001 | 0x0004 | 0x0020;
      final dFrame1 = <int>[distFlags & 0xFF, 0x00, 0x0A, 0x00, 0x00, 0xC8, 0x00]; // 10m
      final dFrame2 = <int>[distFlags & 0xFF, 0x00, 0x14, 0x00, 0x00, 0xC8, 0x00]; // 20m
      final m3 = decoder.decode(dFrame1, m2, 2500);
      final m4 = decoder.decode(dFrame2, m3, 3000);
      expect(decoder.isUsingSyntheticDistance, isFalse);
      expect(m4.totalDistance, equals(20));
    });

    test('Stabilizer tolère une trame partielle (distance ou allure seule sans watts ni SPM)', () {
      final stabilizer = RowingMetricsStabilizer(holdDurationMs: 4500);

      // Paquet distance seule
      final s1 = stabilizer.stabilize(
        const RowingMetrics(totalDistance: 8, isMoving: true),
        nowMs: 1000,
      );
      expect(s1.isMoving, isTrue);

      // Paquet allure seule sans watts ni SPM
      final s2 = stabilizer.stabilize(
        const RowingMetrics(instantPace: 120, totalDistance: 8, isMoving: true),
        nowMs: 1800,
      );
      expect(s2.isMoving, isTrue);
      expect(s2.instantPace, equals(120));
    });

    test('BleFtmsDiagnosticSnapshot formate une ligne compacte exploitable', () {
      final snap = BleFtmsDiagnosticSnapshot(
        protocolLabel: 'FTMS 0x2AD1',
        rawHex: '24 00 34 0a 00 64 00 00 c8 00',
        length: 10,
        receivedAt: DateTime(2026, 12, 26, 8, 15, 30, 400),
        flagsHex: '0x0024',
        watts: 200,
        distance: 100,
        strokeRate: 26.0,
        packetCount: 7,
        negotiatedMtu: 512,
        notifyEnabled: true,
      );

      final line = snap.formatCompactLine();
      expect(line, contains('FTMS 0x2AD1 #7'));
      expect(line, contains('08:15:30.4'));
      expect(line, contains('MTU=512'));
      expect(line, contains('flg=0x0024'));
      expect(line, contains('len=10'));
      expect(line, contains('200W 100m 26.0spm'));
    });
  });
}
