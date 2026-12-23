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

  test('Reset SmartRow sous 20 m après reTareToZero ne bloque pas la distance à 0', () {
    final decoder = BleFtmsDecoder();
    decoder.reset();
    decoder.isFirstPacket = true;

    // Échauffement de 15 m avant le départ
    var m = decoder.decodeSmartRowBytes('d000152400005\r'.codeUnits);
    expect(m.totalDistance, equals(0));

    decoder.reTareToZero();
    m = m.copyWith(totalDistance: 0, strokeCount: 0);

    // La poulie SmartRow redémarre à 0 m
    m = decoder.decodeSmartRowBytes('d000002400000\r'.codeUnits, m);
    expect(m.totalDistance, equals(0));

    // Coups suivants : la distance doit progresser dès les premiers mètres
    m = decoder.decodeSmartRowBytes('d000082500001\r'.codeUnits, m);
    expect(m.totalDistance, equals(8));
    expect(m.strokeCount, equals(1));
  });

  test('Chute brute SmartRow au-dessus de 5 m re-cale la baseline sans bloquer à 0', () {
    final decoder = BleFtmsDecoder();
    decoder.reset();
    decoder.isFirstPacket = true;

    // Valeur initiale élevée (ex: session précédente ou trame parasite)
    var m = decoder.decodeSmartRowBytes('d005002500010\r'.codeUnits);
    decoder.reTareToZero();
    m = m.copyWith(totalDistance: 0, strokeCount: 0);

    // Poulie envoie une distance réelle plus basse (> 5 m)
    m = decoder.decodeSmartRowBytes('d000122550001\r'.codeUnits, m);
    expect(m.totalDistance, equals(0));

    // Progression immédiate au coup suivant
    m = decoder.decodeSmartRowBytes('d000202600002\r'.codeUnits, m);
    expect(m.totalDistance, equals(8));
  });

  test('Micro-variation de 1 m sur SmartRow ne crée pas de distance fantôme', () {
    final decoder = BleFtmsDecoder();
    decoder.reset();
    decoder.isFirstPacket = true;

    var m = decoder.decodeSmartRowBytes('d001002500010\r'.codeUnits);
    decoder.reTareToZero();
    m = m.copyWith(totalDistance: 0, strokeCount: 0);

    m = decoder.decodeSmartRowBytes('d000992500010\r'.codeUnits, m);
    expect(m.totalDistance, equals(0));

    m = decoder.decodeSmartRowBytes('d001002500010\r'.codeUnits, m);
    expect(m.totalDistance, equals(0));
  });

  test('Reset SmartRow en cours de course conserve la distance déjà parcourue', () {
    final decoder = BleFtmsDecoder();
    decoder.reset();
    decoder.isFirstPacket = true;

    var m = decoder.decodeSmartRowBytes('d001002500010\r'.codeUnits);
    m = decoder.decodeSmartRowBytes('d001502500015\r'.codeUnits, m);
    expect(m.totalDistance, equals(50));

    // Reset partiel (ex: poulie repart à 10 m)
    m = decoder.decodeSmartRowBytes('d000102500001\r'.codeUnits, m);
    expect(m.totalDistance, equals(50));

    m = decoder.decodeSmartRowBytes('d000222500002\r'.codeUnits, m);
    expect(m.totalDistance, equals(62));
  });
}
