import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/config/app_config.dart';

void main() {
  group('AppConfig.formatVersion', () {
    test('retire le préfixe v ou V', () {
      expect(AppConfig.formatVersion('v1.0.15'), '1.0.15');
      expect(AppConfig.formatVersion('V2.3.4'), '2.3.4');
    });

    test('conserve une version sans préfixe et trim les espaces', () {
      expect(AppConfig.formatVersion(' 1.0.15 '), '1.0.15');
    });

    test('retourne dev si vide ou invalide', () {
      expect(AppConfig.formatVersion(''), 'dev');
      expect(AppConfig.formatVersion('   '), 'dev');
      expect(AppConfig.formatVersion('v'), 'dev');
    });
  });

  group('AppConfig.appVersion', () {
    test('retourne dev par défaut sans dart-define', () {
      expect(AppConfig.appVersion, 'dev');
    });
  });
}
