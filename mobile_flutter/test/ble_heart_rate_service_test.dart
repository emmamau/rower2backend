import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/services/ble_heart_rate_service.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';

void main() {
  group('decodeHeartRateMeasurement (0x2A37)', () {
    test('decodes 8-bit heart rate when flag bit 0 is 0', () {
      expect(decodeHeartRateMeasurement([0x00, 142]), 142);
      expect(decodeHeartRateMeasurement([0x06, 175, 0x10, 0x01]), 175);
    });

    test('decodes 16-bit little-endian heart rate when flag bit 0 is 1', () {
      expect(decodeHeartRateMeasurement([0x01, 0xC8, 0x00]), 200);
      expect(decodeHeartRateMeasurement([0x01, 0x04, 0x01]), 260);
    });

    test('returns null for empty or truncated packets', () {
      expect(decodeHeartRateMeasurement([]), isNull);
      expect(decodeHeartRateMeasurement([0x00]), isNull);
      expect(decodeHeartRateMeasurement([0x01, 0x90]), isNull);
    });

    test('clamps extreme values to 300 bpm', () {
      expect(decodeHeartRateMeasurement([0x01, 0xF4, 0x01]), 300);
    });
  });

  group('RegattaMetricKey.heartRate', () {
    test('parses heartRate from string and exists in catalog', () {
      expect(RegattaMetricKey.fromString('heartRate'), RegattaMetricKey.heartRate);
      expect(
        regattaMetricsCatalog.any((m) => m.key == RegattaMetricKey.heartRate),
        isTrue,
      );
    });
  });
}
