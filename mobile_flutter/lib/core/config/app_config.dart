import 'dart:convert';
import 'package:crypto/crypto.dart';

class AppConfig {
  static const String _prodApiUrl = 'https://rower-api-service.onrender.com';
  static const String _devApiUrl = 'https://rowerrace-api-dev.onrender.com';
  static const String _prodWebUrl = 'https://rowerrace.com';
  static const String _devWebUrl = 'https://rowerrace-web-dev.onrender.com';
  static const String _defaultFlutterAppSecret = 'ROWER_FLUTTER_MOBILE_SECURE_KEY_2026';
  static const String _defaultAppVersion = 'dev';

  /// Environnement injecté à la compilation via --dart-define=ENV=dev|prod.
  /// Par sécurité, toute valeur non-"prod" est traitée comme "dev" (refus de cibler la PROD).
  static String get appEnv {
    const fromEnv = String.fromEnvironment('ENV', defaultValue: 'dev');
    final normalized = fromEnv.trim().toLowerCase();
    return (normalized == 'prod' || normalized == 'production') ? 'prod' : 'dev';
  }

  static bool get isDev => appEnv != 'prod';
  static bool get isProd => appEnv == 'prod';

  /// Version de l'application injectée à la compilation via
  /// --dart-define=APP_VERSION=... (sans préfixe "v"), sinon "dev".
  static String get appVersion {
    const fromEnv = String.fromEnvironment('APP_VERSION');
    return formatVersion(fromEnv);
  }

  /// Normalise une chaîne de version (retire les espaces et le préfixe "v"/"V").
  static String formatVersion(String rawVersion) {
    final trimmed = rawVersion.trim();
    if (trimmed.isEmpty) {
      return _defaultAppVersion;
    }
    final withoutPrefix = trimmed.replaceFirst(RegExp(r'^[vV]'), '');
    return withoutPrefix.isEmpty ? _defaultAppVersion : withoutPrefix;
  }

  /// URL d'API définie au moment de la compilation via --dart-define=API_URL=...
  /// En mode DEV, refuse de fallback sur l'API PROD (utilise rowerrace-api-dev).
  static String get defaultBaseUrl {
    const fromEnv = String.fromEnvironment('API_URL');
    if (fromEnv.isNotEmpty) {
      final clean = fromEnv.trim().replaceAll(RegExp(r'/+$'), '');
      if (isDev && (clean.contains('rower-api-service') || clean.contains('rowerrace.com'))) {
        return _devApiUrl;
      }
      return clean;
    }
    return isProd ? _prodApiUrl : _devApiUrl;
  }

  /// URL de la plateforme web définie via --dart-define=WEB_URL=...
  /// En mode DEV, pointe vers rowerrace-web-dev.onrender.com.
  static String get webBaseUrl {
    const fromEnv = String.fromEnvironment('WEB_URL');
    if (fromEnv.isNotEmpty) {
      final clean = sanitizeUrl(fromEnv);
      if (isDev && clean.contains('rowerrace.com')) {
        return _devWebUrl;
      }
      return clean;
    }
    return isProd ? _prodWebUrl : _devWebUrl;
  }

  /// Construit l'URI complète vers l'application web avec la langue active.
  static Uri buildWebUri({String path = '', String? lang}) {
    final base = Uri.parse(webBaseUrl);
    final cleanPath = path.replaceAll(RegExp(r'^/+'), '');
    final queryParameters = Map<String, String>.from(base.queryParameters);
    if (lang != null && lang.trim().isNotEmpty) {
      queryParameters['lang'] = lang.trim();
    }
    return base.replace(
      path: cleanPath.isEmpty ? base.path : '/$cleanPath',
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
  }

  /// Secret partagé pour la signature HMAC anti-triche Flutter, défini via
  /// --dart-define=FLUTTER_APP_SECRET=... ou repli sur la clé par défaut.
  static String get flutterAppSecret {
    const fromEnv = String.fromEnvironment('FLUTTER_APP_SECRET');
    if (fromEnv.isNotEmpty) {
      return fromEnv.trim();
    }
    return _defaultFlutterAppSecret;
  }

  /// Génère la signature HMAC-SHA256 attendue par AntiCheatService (fenêtre de 5 min)
  static String generateFlutterSignature(String deviceId, {int? timestampSec}) {
    final cleanDev = deviceId.trim();
    final nowSec = timestampSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final tBucket = nowSec ~/ 300;
    final hmac = Hmac(sha256, utf8.encode(flutterAppSecret));
    final digest = hmac.convert(utf8.encode('FLUTTER_MOBILE:$cleanDev:$tBucket'));
    return digest.toString();
  }

  /// Nettoie une URL pour s'assurer du protocole https/http sans slash terminal
  static String sanitizeUrl(String url) {
    var clean = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isNotEmpty && !clean.startsWith('http://') && !clean.startsWith('https://')) {
      clean = 'https://$clean';
    }
    return clean.isEmpty ? (isProd ? _prodApiUrl : _devApiUrl) : clean;
  }
}
