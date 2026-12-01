import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_decoder.dart';

void main() {
  test('reTareToZero avant le premier paquet conserve la tare initiale SmartRow', () {
    final decoder = BleFtmsDecoder();
    decoder.reset();
    decoder.isFirstPacket = true;
    decoder.reTareToZero(); // appele au demarrage de session, avant toute trame

    // Distance cumulee brute de la poulie : 1000 m, 10 coups
    var m = decoder.decodeSmartRowBytes('d010002540010\r'.codeUnits);
    expect(m.totalDistance, equals(0));
    expect(m.strokeCount, equals(0));
    expect(m.strokeRate, equals(25.4));

    m = decoder.decodeSmartRowBytes('d010152540012\r'.codeUnits, m);
    expect(m.totalDistance, equals(15));
    expect(m.strokeCount, equals(2));
  });

  test('Chaine ASCII SmartRow V3 ne corrompt pas la tare initiale sur la lettre a', () {
    final decoder = BleFtmsDecoder();
    decoder.reset();
    decoder.isFirstPacket = true;

    // La lettre 'a' dans "SmartRow" ne doit pas être interprétée comme une trame énergie 'a'
    var m = decoder.decodeSmartRowBytes("SmartRow 'V3.10'\r\n".codeUnits);
    expect(decoder.isFirstPacket, isTrue);
    expect(m.totalDistance, equals(0));

    // Première vraie trame à 100 m : la tare s'aligne sur 100 m (0 m affichés)
    m = decoder.decodeSmartRowBytes('d001002500010\r'.codeUnits, m);
    expect(m.totalDistance, equals(0));
    expect(m.strokeRate, equals(25.0));

    // Trame suivante à 112 m -> +12 m
    m = decoder.decodeSmartRowBytes('d001122600011\r'.codeUnits, m);
    expect(m.totalDistance, equals(12));
    expect(m.strokeCount, equals(1));
  });
}
