import 'dart:ui';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../storage/secure_storage_service.dart';
import 'app_strings.dart';

class AppLanguageOption {
  final String code;
  final String label;
  final String flag;

  const AppLanguageOption({
    required this.code,
    required this.label,
    required this.flag,
  });
}

const List<AppLanguageOption> kSupportedLanguages = [
  AppLanguageOption(code: 'fr', label: 'Français', flag: '🇫🇷'),
  AppLanguageOption(code: 'en', label: 'English', flag: '🇬🇧'),
  AppLanguageOption(code: 'de', label: 'Deutsch', flag: '🇩🇪'),
  AppLanguageOption(code: 'es', label: 'Español', flag: '🇪🇸'),
  AppLanguageOption(code: 'it', label: 'Italiano', flag: '🇮🇹'),
  AppLanguageOption(code: 'pt', label: 'Português', flag: '🇵🇹'),
  AppLanguageOption(code: 'nl', label: 'Nederlands', flag: '🇳🇱'),
];

final i18nProvider = StateNotifierProvider<I18nNotifier, String>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  return I18nNotifier(storage);
});

class I18nNotifier extends StateNotifier<String> {
  final SecureStorageService _storage;
  final Locale Function() _systemLocaleProvider;
  bool _isAutoMode = true;

  static const String autoLanguageCode = 'auto';
  static const Set<String> _supportedCodes = {'fr', 'en', 'de', 'es', 'it', 'pt', 'nl'};

  I18nNotifier(
    this._storage, {
    Locale Function()? systemLocaleProvider,
  })  : _systemLocaleProvider = systemLocaleProvider ?? _defaultLocaleProvider,
        super(_resolveDefaultLanguage(systemLocaleProvider ?? _defaultLocaleProvider)) {
    _loadSavedLanguage();
  }

  static Locale _defaultLocaleProvider() => PlatformDispatcher.instance.locale;

  /// True when the app follows the device/system language automatically.
  bool get isAutoMode => _isAutoMode;

  /// The language code currently resolved from the device locale (fallback: 'en').
  String get resolvedSystemLanguage => _resolveDefaultLanguage(_systemLocaleProvider);

  static bool isSupported(String? code) {
    if (code == null) return false;
    return _supportedCodes.contains(code.trim().toLowerCase());
  }

  static AppLanguageOption optionFor(String code) {
    final normalized = code.trim().toLowerCase();
    return kSupportedLanguages.firstWhere(
      (opt) => opt.code == normalized,
      orElse: () => kSupportedLanguages[1], // English fallback
    );
  }

  static String resolveLanguageCode(String? languageCode) {
    final normalized = (languageCode ?? '').trim().toLowerCase();
    return _supportedCodes.contains(normalized) ? normalized : 'en';
  }

  static String _resolveDefaultLanguage([Locale Function()? localeProvider]) {
    final provider = localeProvider ?? _defaultLocaleProvider;
    final systemLocale = provider().languageCode.toLowerCase();
    return resolveLanguageCode(systemLocale);
  }

  Future<void> _loadSavedLanguage() async {
    final saved = (await _storage.getLanguage())?.trim().toLowerCase();
    if (saved == null || saved.isEmpty || saved == autoLanguageCode) {
      _isAutoMode = true;
      state = _resolveDefaultLanguage(_systemLocaleProvider);
    } else if (_supportedCodes.contains(saved)) {
      _isAutoMode = false;
      state = saved;
    }
  }

  Future<void> setLanguage(String lang) async {
    final normalized = lang.trim().toLowerCase();
    if (normalized == autoLanguageCode) {
      await setAutoLanguage();
      return;
    }
    if (!_supportedCodes.contains(normalized)) return;
    _isAutoMode = false;
    state = normalized;
    await _storage.saveLanguage(normalized);
  }

  Future<void> setAutoLanguage() async {
    _isAutoMode = true;
    state = _resolveDefaultLanguage(_systemLocaleProvider);
    await _storage.saveLanguage(autoLanguageCode);
  }

  /// Re-evaluates the system locale when in automatic mode (e.g. on OS locale change).
  void refreshSystemLanguage() {
    if (!_isAutoMode) return;
    final resolved = _resolveDefaultLanguage(_systemLocaleProvider);
    if (state != resolved) {
      state = resolved;
    }
  }

  String t(String key, [Map<String, dynamic>? params]) {
    return AppStrings.get(key, state, params);
  }
}
