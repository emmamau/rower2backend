import 'locales/strings_buoy_hunt.dart';
import 'locales/strings_de.dart';
import 'locales/strings_en.dart';
import 'locales/strings_es.dart';
import 'locales/strings_fr.dart';
import 'locales/strings_it.dart';
import 'locales/strings_nl.dart';
import 'locales/strings_pt.dart';

/// Dictionnaire de chaînes multilingues pour RowerRace Mobile (FR / EN / DE / ES / IT / PT / NL).
class AppStrings {
  static const Map<String, Map<String, String>> _localizedValues = {
    'fr': stringsFr,
    'en': stringsEn,
    'de': stringsDe,
    'es': stringsEs,
    'it': stringsIt,
    'pt': stringsPt,
    'nl': stringsNl,
  };

  static String get(String key, String languageCode, [Map<String, dynamic>? params]) {
    final lang = _localizedValues.containsKey(languageCode) ? languageCode : 'en';
    var template = _localizedValues[lang]?[key] ??
        stringsBuoyHunt[lang]?[key] ??
        _localizedValues['en']?[key] ??
        key;
    if (params != null && params.isNotEmpty) {
      params.forEach((paramKey, value) {
        template = template.replaceAll('{$paramKey}', value.toString());
      });
    }
    return template;
  }
}
