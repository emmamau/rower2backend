import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/app_strings.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/localization/language_selector_sheet.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_en.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_fr.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_nl.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';

class _InMemoryLanguageStorage extends SecureStorageService {
  String? savedLanguage;

  _InMemoryLanguageStorage([this.savedLanguage]);

  @override
  Future<String?> getLanguage() async => savedLanguage;

  @override
  Future<void> saveLanguage(String lang) async {
    final normalized = lang.trim().toLowerCase();
    if (normalized.isEmpty || normalized == I18nNotifier.autoLanguageCode) {
      savedLanguage = null;
    } else {
      savedLanguage = normalized;
    }
  }
}

void main() {
  group('Dutch (nl) localization completeness', () {
    test('kSupportedLanguages includes Dutch (nl) with Netherlands flag', () {
      expect(I18nNotifier.isSupported('nl'), isTrue);
      expect(I18nNotifier.isSupported('NL'), isTrue);
      final nlOpt = I18nNotifier.optionFor('nl');
      expect(nlOpt.code, 'nl');
      expect(nlOpt.label, 'Nederlands');
      expect(nlOpt.flag, '🇳🇱');
      expect(kSupportedLanguages.length, 7);
    });

    test('stringsNl contains 100% of keys from stringsFr and stringsEn with matching placeholders', () {
      final placeholderRe = RegExp(r'\{[a-zA-Z0-9_]+\}');
      final allKeys = {...stringsFr.keys, ...stringsEn.keys};

      for (final key in allKeys) {
        expect(
          stringsNl.containsKey(key),
          isTrue,
          reason: 'Missing key "$key" in stringsNl',
        );
        final nlVal = stringsNl[key]!;
        expect(
          nlVal.trim().isNotEmpty,
          isTrue,
          reason: 'Empty Dutch translation for "$key"',
        );

        final enPlaceholders = placeholderRe
            .allMatches(stringsEn[key] ?? '')
            .map((m) => m.group(0)!)
            .toList()
          ..sort();
        final nlPlaceholders = placeholderRe
            .allMatches(nlVal)
            .map((m) => m.group(0)!)
            .toList()
          ..sort();
        expect(
          nlPlaceholders,
          equals(enPlaceholders),
          reason: 'Placeholder mismatch for "$key": NL=$nlPlaceholders EN=$enPlaceholders',
        );
      }

      expect(AppStrings.get('language', 'nl'), 'Taal');
      expect(AppStrings.get('language_auto', 'nl'), 'Auto (Systeem)');
      expect(AppStrings.get('btn_start_race', 'nl'), 'DEELNEMEN AAN REGATTA');
    });
  });

  group('I18nNotifier auto-detection and manual override', () {
    test('detects Dutch system locale (nl_NL and nl_BE) automatically', () async {
      final storage = _InMemoryLanguageStorage();
      final notifierNl = I18nNotifier(
        storage,
        systemLocaleProvider: () => const Locale('nl', 'NL'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifierNl.isAutoMode, isTrue);
      expect(notifierNl.state, 'nl');

      final notifierBe = I18nNotifier(
        storage,
        systemLocaleProvider: () => const Locale('nl', 'BE'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifierBe.isAutoMode, isTrue);
      expect(notifierBe.state, 'nl');
    });

    test('falls back to English for unsupported system locales', () async {
      final storage = _InMemoryLanguageStorage();
      final notifier = I18nNotifier(
        storage,
        systemLocaleProvider: () => const Locale('ja', 'JP'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifier.isAutoMode, isTrue);
      expect(notifier.state, 'en');
    });

    test('manual selection overrides system locale and persists; setAutoLanguage restores auto mode', () async {
      var currentSystemLocale = const Locale('nl', 'NL');
      final storage = _InMemoryLanguageStorage();
      final notifier = I18nNotifier(
        storage,
        systemLocaleProvider: () => currentSystemLocale,
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state, 'nl');
      expect(notifier.isAutoMode, isTrue);

      // Manual override to French
      await notifier.setLanguage('fr');
      expect(notifier.isAutoMode, isFalse);
      expect(notifier.state, 'fr');
      expect(storage.savedLanguage, 'fr');

      // System locale changes while in manual mode -> ignored
      currentSystemLocale = const Locale('de', 'DE');
      notifier.refreshSystemLanguage();
      expect(notifier.state, 'fr');

      // Switch back to Auto -> immediately picks up system locale (de)
      await notifier.setAutoLanguage();
      expect(notifier.isAutoMode, isTrue);
      expect(notifier.state, 'de');
      expect(storage.savedLanguage, isNull);

      // Subsequent system locale change to Dutch -> immediately switches to nl
      currentSystemLocale = const Locale('nl', 'NL');
      notifier.refreshSystemLanguage();
      expect(notifier.state, 'nl');
    });

    test('restores persisted manual language on startup', () async {
      final storage = _InMemoryLanguageStorage('nl');
      final notifier = I18nNotifier(
        storage,
        systemLocaleProvider: () => const Locale('en', 'US'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifier.isAutoMode, isFalse);
      expect(notifier.state, 'nl');
    });
  });

  group('Language picker sheet widget', () {
    testWidgets('shows Auto + all 7 languages including Nederlands on compact landscape without overflow', (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final storage = _InMemoryLanguageStorage();
      final notifier = I18nNotifier(
        storage,
        systemLocaleProvider: () => const Locale('en', 'US'),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            i18nProvider.overrideWith((_) => notifier),
          ],
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(actions: const [LanguageAppBarButton()]),
              body: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open language picker sheet
      await tester.tap(find.byType(LanguageAppBarButton));
      await tester.pumpAndSettle();

      expect(find.text('Auto (System)'), findsOneWidget);
      expect(find.text('Français'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);

      // Scroll to Nederlands and tap it
      await tester.scrollUntilVisible(
        find.text('Nederlands'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Nederlands'), findsOneWidget);
      await tester.tap(find.text('Nederlands'));
      await tester.pumpAndSettle();

      expect(notifier.state, 'nl');
      expect(notifier.isAutoMode, isFalse);
      expect(storage.savedLanguage, 'nl');
    });
  });
}
