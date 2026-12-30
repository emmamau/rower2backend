import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/theme/app_theme.dart';
import 'core/localization/app_strings.dart';
import 'core/localization/i18n_service.dart';
import 'core/navigation/deep_link_service.dart';
import 'core/notifications/notification_service.dart';
import 'core/utils/orientation_helper.dart';
import 'core/utils/system_ui_helper.dart';
import 'core/utils/wakelock_service.dart';
import 'features/ble/services/ble_ftms_broadcaster_service.dart';
import 'features/race/services/garmin_public_race_auto_join_service.dart';
import 'features/splash/screens/esport_splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Activer le mode plein écran immersif sticky sur toute l'application
  await SystemUiHelper.applyImmersiveSticky();

  // Verrouiller l'application en paysage par défaut au démarrage
  // (l'utilisateur peut déverrouiller la rotation via l'icône dédiée).
  await OrientationHelper.initializeLocked();

  runApp(
    const ProviderScope(
      child: RowerRaceApp(),
    ),
  );
}

class RowerRaceApp extends ConsumerStatefulWidget {
  const RowerRaceApp({super.key});

  @override
  ConsumerState<RowerRaceApp> createState() => _RowerRaceAppState();
}

class _RowerRaceAppState extends ConsumerState<RowerRaceApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      SystemUiHelper.applyImmersiveSticky();
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    ref.read(i18nProvider.notifier).refreshSystemLanguage();
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(i18nProvider);
    ref.watch(bleFtmsBroadcasterProvider);
    ref.watch(wakelockServiceProvider);
    ref.watch(garminPublicRaceAutoJoinProvider);
    ref.read(deepLinkProvider.notifier).initialize();
    ref.read(notificationServiceProvider).initialize();

    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: AppConfig.isDev
          ? '${AppStrings.get('app_title', lang)} DEV'
          : AppStrings.get('app_title', lang),
      debugShowCheckedModeBanner: false,
      locale: Locale(lang),
      theme: AppTheme.darkTheme,
      home: const EsportSplashScreen(),
      builder: (context, child) {
        if (!AppConfig.isDev || child == null) {
          return child ?? const SizedBox.shrink();
        }
        return Banner(
          message: 'DEV',
          location: BannerLocation.topEnd,
          color: const Color(0xFFF59E0B),
          textStyle: const TextStyle(
            color: Color(0xFF111827),
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
          ),
          child: child,
        );
      },
    );
  }
}
