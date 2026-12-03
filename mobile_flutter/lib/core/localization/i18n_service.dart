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
];

final i18nProvider = StateNotifierProvider<I18nNotifier, String>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  return I18nNotifier(storage);
});

class I18nNotifier extends StateNotifier<String> {
  final SecureStorageService _storage;

  static const Set<String> _supportedCodes = {'fr', 'en', 'de', 'es', 'it', 'pt'};

  I18nNotifier(this._storage) : super(_resolveDefaultLanguage()) {
    _loadSavedLanguage();
  }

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

  static String _resolveDefaultLanguage() {
    final systemLocale = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
    return _supportedCodes.contains(systemLocale) ? systemLocale : 'en';
  }

  Future<void> _loadSavedLanguage() async {
    final saved = await _storage.getLanguage();
    if (saved != null && _supportedCodes.contains(saved.trim().toLowerCase())) {
      state = saved.trim().toLowerCase();
    }
  }

  Future<void> setLanguage(String lang) async {
    final normalized = lang.trim().toLowerCase();
    if (!_supportedCodes.contains(normalized)) return;
    state = normalized;
    await _storage.saveLanguage(normalized);
  }

  String t(String key, [Map<String, dynamic>? params]) {
    return AppStrings.get(key, state, params);
  }
}
