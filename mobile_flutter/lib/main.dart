import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'core/localization/app_strings.dart';
import 'core/localization/i18n_service.dart';
import 'core/navigation/deep_link_service.dart';
import 'core/notifications/notification_service.dart';
import 'core/utils/orientation_helper.dart';
import 'core/utils/wakelock_service.dart';
import 'features/ble/services/ble_ftms_broadcaster_service.dart';
import 'features/race/services/garmin_public_race_auto_join_service.dart';
import 'features/splash/screens/esport_splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Configuration de l'affichage système (barres de statut et de navigation sombres)
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF0F141E),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  // Verrouiller l'application en paysage par défaut au démarrage
  // (l'utilisateur peut déverrouiller la rotation via l'icône dédiée).
  await OrientationHelper.initializeLocked();

  runApp(
    const ProviderScope(
      child: RowerRaceApp(),
    ),
  );
}

class RowerRaceApp extends ConsumerWidget {
  const RowerRaceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(i18nProvider);
    ref.watch(bleFtmsBroadcasterProvider);
    ref.watch(wakelockServiceProvider);
    ref.watch(garminPublicRaceAutoJoinProvider);
    ref.read(deepLinkProvider.notifier).initialize();
    ref.read(notificationServiceProvider).initialize();

    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: AppStrings.get('app_title', lang),
      debugShowCheckedModeBanner: false,
      locale: Locale(lang),
      theme: AppTheme.darkTheme,
      home: const EsportSplashScreen(),
    );
  }
}
