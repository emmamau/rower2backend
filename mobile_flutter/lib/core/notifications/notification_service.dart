import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../features/private_rooms/models/private_room_models.dart';
import '../localization/i18n_service.dart';
import '../navigation/deep_link_service.dart';
import '../network/api_client.dart';
import '../storage/secure_storage_service.dart';
import 'reminder_scheduler_logic.dart';

const String kRowerRaceNotificationChannelId = 'rowerrace_notifications';
const String kRowerRaceNotificationChannelName = 'RowerRace Notifications';
const String kRowerRaceNotificationChannelDesc =
    'Invitations, rappels 30 minutes avant le départ et annulations';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Firebase non configuré sur cet environnement (ex. build local sans google-services.json)
  }
}

final notificationsEnabledProvider =
    StateNotifierProvider<NotificationsEnabledNotifier, bool>((ref) {
  return NotificationsEnabledNotifier(ref);
});

class NotificationsEnabledNotifier extends StateNotifier<bool> {
  final Ref _ref;

  NotificationsEnabledNotifier(this._ref) : super(true) {
    _load();
  }

  Future<void> _load() async {
    try {
      final enabled =
          await _ref.read(secureStorageServiceProvider).getNotificationsEnabled();
      if (mounted) state = enabled;
    } catch (_) {
      // noop
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await _ref.read(secureStorageServiceProvider).setNotificationsEnabled(enabled);
    final service = _ref.read(notificationServiceProvider);
    if (enabled) {
      await service.requestPermissionsIfNeeded();
      await service.syncTokenWithBackend();
    } else {
      await service.cancelAllScheduledReminders();
    }
    try {
      await _ref.read(apiClientProvider).updateNotificationPreferences(
            notificationsEnabled: enabled,
            language: _ref.read(i18nProvider),
          );
    } catch (_) {
      // Sync best-effort (hors ligne ou invité)
    }
  }
}

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService(ref);
});

class NotificationService {
  final Ref _ref;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final StreamController<NotificationPayload> _incomingEventController =
      StreamController<NotificationPayload>.broadcast();

  bool _initialized = false;
  bool _firebaseAvailable = false;
  bool _permissionRequested = false;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _foregroundMsgSub;
  StreamSubscription<RemoteMessage>? _openedAppSub;

  NotificationService(this._ref);

  /// Flux émis lorsqu'une notification push arrive pendant que l'app est au premier plan.
  Stream<NotificationPayload> get incomingEvents =>
      _incomingEventController.stream;

  bool get isFirebaseAvailable => _firebaseAvailable;

  String get _platformName {
    if (kIsWeb) return 'web';
    if (Platform.isIOS) return 'ios';
    return 'android';
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      tz_data.initializeTimeZones();
    } catch (_) {
      // noop
    }

    // 1. Initialisation des notifications locales
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const initSettings = InitializationSettings(
        android: androidInit,
        iOS: iosInit,
      );

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final parsed = NotificationPayload.tryParseJson(response.payload);
          if (parsed != null) {
            _handleNotificationTap(parsed);
          }
        },
      );

      // Création explicite du canal haute importance sur Android 8+
      final androidPlugin =
          _localNotifications.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          kRowerRaceNotificationChannelId,
          kRowerRaceNotificationChannelName,
          description: kRowerRaceNotificationChannelDesc,
          importance: Importance.high,
        ),
      );

      // Gestion d'un lancement à froid via une notification locale
      final launchDetails =
          await _localNotifications.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true) {
        final parsed = NotificationPayload.tryParseJson(
          launchDetails?.notificationResponse?.payload,
        );
        if (parsed != null) {
          _handleNotificationTap(parsed);
        }
      }
    } catch (e) {
      debugPrint('[NotificationService] Local notifications init skipped: $e');
    }

    // 2. Initialisation sûre de Firebase / FCM (dégradation propre si non configuré)
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _firebaseAvailable = true;
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      _foregroundMsgSub =
          FirebaseMessaging.onMessage.listen(_onForegroundMessage);
      _openedAppSub =
          FirebaseMessaging.onMessageOpenedApp.listen(_onMessageOpenedApp);
      _tokenRefreshSub =
          FirebaseMessaging.instance.onTokenRefresh.listen((newToken) {
        _uploadToken(newToken);
      });

      final initialMsg = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMsg != null) {
        _onMessageOpenedApp(initialMsg);
      }
    } catch (e) {
      _firebaseAvailable = false;
      debugPrint('[NotificationService] Firebase unavailable (local mode): $e');
    }
  }

  /// Demande les permissions système (Android 13+ POST_NOTIFICATIONS / iOS) sans bloquer l'app.
  Future<bool> requestPermissionsIfNeeded() async {
    if (_permissionRequested) {
      return true;
    }
    _permissionRequested = true;
    bool granted = true;

    try {
      final androidPlugin =
          _localNotifications.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        final res = await androidPlugin.requestNotificationsPermission();
        if (res == false) granted = false;
      }

      final iosPlugin =
          _localNotifications.resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>();
      if (iosPlugin != null) {
        final res = await iosPlugin.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        if (res == false) granted = false;
      }
    } catch (_) {
      // Ne jamais bloquer l'utilisation en cas de refus ou plateforme non supportée
    }

    if (_firebaseAvailable) {
      try {
        final settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        if (settings.authorizationStatus == AuthorizationStatus.denied) {
          granted = false;
        }
      } catch (_) {
        // noop
      }
    }

    return granted;
  }

  Future<void> syncTokenWithBackend() async {
    if (!_firebaseAvailable) return;
    final storage = _ref.read(secureStorageServiceProvider);
    final jwt = await storage.getJwtToken();
    if (jwt == null || jwt.trim().isEmpty) return;

    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.trim().isNotEmpty) {
        await _uploadToken(token);
      }
    } catch (e) {
      debugPrint('[NotificationService] getToken skipped: $e');
    }
  }

  Future<void> _uploadToken(String token) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) return;
    final storage = _ref.read(secureStorageServiceProvider);
    final jwt = await storage.getJwtToken();
    if (jwt == null || jwt.trim().isEmpty) return;

    try {
      final enabled = await storage.getNotificationsEnabled();
      final lang = _ref.read(i18nProvider);
      await _ref.read(apiClientProvider).registerPushToken(
            token: cleanToken,
            platform: _platformName,
            language: lang,
            notificationsEnabled: enabled,
          );
      await storage.setLastFcmToken(cleanToken);
    } catch (e) {
      debugPrint('[NotificationService] Failed to register FCM token: $e');
    }
  }

  Future<void> unregisterToken() async {
    final storage = _ref.read(secureStorageServiceProvider);
    final lastToken = await storage.getLastFcmToken();
    try {
      await _ref.read(apiClientProvider).unregisterPushToken(token: lastToken);
    } catch (_) {
      // Best-effort
    }
    await storage.setLastFcmToken(null);
    await cancelAllScheduledReminders();
  }

  Future<void> syncLanguagePreference(String lang) async {
    try {
      final storage = _ref.read(secureStorageServiceProvider);
      final jwt = await storage.getJwtToken();
      if (jwt == null || jwt.trim().isEmpty) return;
      final apiClient = _ref.read(apiClientProvider);
      try {
        await apiClient.updateUserLanguage(lang);
      } catch (_) {
        // Best-effort
      }
      try {
        await apiClient.updateNotificationPreferences(language: lang);
      } catch (_) {
        // Best-effort
      }
    } catch (_) {
      // Best-effort (ex. tests unitaires sans plugin FlutterSecureStorage)
    }
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    final payload = NotificationPayload.fromMap(message.data);
    if (payload.isCancellation) {
      if (payload.roomId != null) {
        await cancelReminder(NotificationEntityType.room, payload.roomId!);
      }
      if (payload.duelId != null) {
        await cancelReminder(NotificationEntityType.duel, payload.duelId!);
      }
    }

    _incomingEventController.add(payload);

    final enabled =
        await _ref.read(secureStorageServiceProvider).getNotificationsEnabled();
    if (!enabled) return;

    final i18n = _ref.read(i18nProvider.notifier);
    final title = message.notification?.title ?? _fallbackTitle(payload, i18n);
    final body = message.notification?.body ?? _fallbackBody(payload, i18n);

    try {
      await _localNotifications.show(
        DateTime.now().millisecondsSinceEpoch & 0x7fffffff,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            kRowerRaceNotificationChannelId,
            kRowerRaceNotificationChannelName,
            channelDescription: kRowerRaceNotificationChannelDesc,
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: jsonEncode(message.data),
      );
    } catch (e) {
      debugPrint('[NotificationService] Failed to show foreground notif: $e');
    }
  }

  void _onMessageOpenedApp(RemoteMessage message) {
    final payload = NotificationPayload.fromMap(message.data);
    _handleNotificationTap(payload);
  }

  void _handleNotificationTap(NotificationPayload payload) {
    if (payload.isCancellation) {
      if (payload.roomId != null) {
        cancelReminder(NotificationEntityType.room, payload.roomId!);
      }
      if (payload.duelId != null) {
        cancelReminder(NotificationEntityType.duel, payload.duelId!);
      }
    }
    _ref.read(deepLinkProvider.notifier).handleNotificationPayload(payload);
  }

  String _fallbackTitle(NotificationPayload payload, I18nNotifier i18n) {
    switch (payload.eventType) {
      case PushNotificationEventType.invitationDuel:
        return i18n.t('notif_duel_invite_title');
      case PushNotificationEventType.invitationRoom:
        return i18n.t('notif_room_invite_title');
      case PushNotificationEventType.duelCancelled:
        return i18n.t('notif_duel_cancelled_title');
      case PushNotificationEventType.roomCancelled:
        return i18n.t('notif_room_cancelled_title');
      case PushNotificationEventType.reminderDuel:
        return i18n.t('notif_reminder_duel_title');
      case PushNotificationEventType.reminderRoom:
        return i18n.t('notif_reminder_room_title');
      case PushNotificationEventType.unknown:
        return 'RowerRace';
    }
  }

  String _fallbackBody(NotificationPayload payload, I18nNotifier i18n) {
    final title = payload.title ?? 'RowerRace';
    final host = payload.hostName ?? 'RowerRace';
    switch (payload.eventType) {
      case PushNotificationEventType.invitationDuel:
        return i18n.t('notif_duel_invite_body', {'name': host});
      case PushNotificationEventType.invitationRoom:
        return i18n.t('notif_room_invite_body', {'name': host, 'title': title});
      case PushNotificationEventType.duelCancelled:
        return i18n.t('notif_duel_cancelled_body', {'name': host});
      case PushNotificationEventType.roomCancelled:
        return i18n.t('notif_room_cancelled_body', {'title': title});
      case PushNotificationEventType.reminderDuel:
        return i18n.t('notif_reminder_duel_body', {'title': title});
      case PushNotificationEventType.reminderRoom:
        return i18n.t('notif_reminder_room_body', {'title': title});
      case PushNotificationEventType.unknown:
        return title;
    }
  }

  /// Programme un rappel local exactement 30 minutes avant le départ.
  Future<void> scheduleReminder(ScheduledReminderItem item) async {
    final enabled =
        await _ref.read(secureStorageServiceProvider).getNotificationsEnabled();
    if (!enabled) return;

    final triggerUtc = computeReminderTriggerTime(
      item.scheduledAt,
      DateTime.now().toUtc(),
    );
    if (triggerUtc == null) {
      await cancelReminder(item.type, item.id);
      return;
    }

    await requestPermissionsIfNeeded();

    final i18n = _ref.read(i18nProvider.notifier);
    final isDuel = item.type == NotificationEntityType.duel;
    final title = isDuel
        ? i18n.t('notif_reminder_duel_title')
        : i18n.t('notif_reminder_room_title');
    final body = isDuel
        ? i18n.t('notif_reminder_duel_body', {'title': item.title})
        : i18n.t('notif_reminder_room_body', {'title': item.title});

    try {
      await _localNotifications.zonedSchedule(
        item.notificationId,
        title,
        body,
        tz.TZDateTime.from(triggerUtc, tz.UTC),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            kRowerRaceNotificationChannelId,
            kRowerRaceNotificationChannelName,
            channelDescription: kRowerRaceNotificationChannelDesc,
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: item.toPayloadJson(),
      );
    } catch (e) {
      debugPrint('[NotificationService] Failed to schedule reminder: $e');
    }
  }

  Future<void> cancelReminder(NotificationEntityType type, String id) async {
    if (id.trim().isEmpty) return;
    try {
      await _localNotifications.cancel(computeReminderNotificationId(type, id));
    } catch (_) {
      // noop
    }
  }

  Future<void> cancelAllScheduledReminders() async {
    try {
      await _localNotifications.cancelAll();
    } catch (_) {
      // noop
    }
  }

  /// Réconcilie les rappels locaux programmés avec la liste réelle des salons/duels actifs.
  Future<void> reconcileActiveReminders({
    List<PrivateRoomSummary>? rooms,
    List<DuelChallengeModel>? duels,
  }) async {
    final enabled =
        await _ref.read(secureStorageServiceProvider).getNotificationsEnabled();
    if (!enabled) {
      await cancelAllScheduledReminders();
      return;
    }

    final activeItems = <ScheduledReminderItem>[];
    if (rooms != null) {
      for (final r in rooms) {
        final rawSched = r.scheduledStartTime;
        if (rawSched == null) continue;
        final sched = DateTime.tryParse(rawSched);
        if (sched == null) continue;
        if (r.isObsolete()) {
          continue;
        }
        activeItems.add(
          ScheduledReminderItem(
            type: NotificationEntityType.room,
            id: r.id,
            code: r.code,
            pin: r.pinCode,
            title: r.title,
            scheduledAt: sched,
          ),
        );
      }
    }

    if (duels != null) {
      for (final d in duels) {
        if (!d.isActiveAndValid()) continue;
        final sched = DateTime.tryParse(d.slotStart);
        if (sched == null) continue;
        activeItems.add(
          ScheduledReminderItem(
            type: NotificationEntityType.duel,
            id: d.id,
            code: d.roomCode,
            pin: d.pinCode,
            title: d.title?.isNotEmpty == true ? d.title! : 'Duel 1v1',
            scheduledAt: sched,
          ),
        );
      }
    }

    try {
      final pending = await _localNotifications.pendingNotificationRequests();
      final scheduledIds = pending.map((p) => p.id).toSet();
      final reconciliation = computeReminderReconciliation(
        activeItems: activeItems,
        currentlyScheduledIds: scheduledIds,
        now: DateTime.now().toUtc(),
      );

      for (final cancelId in reconciliation.toCancel) {
        await _localNotifications.cancel(cancelId);
      }
      for (final item in reconciliation.toSchedule) {
        await scheduleReminder(item);
      }
    } catch (e) {
      debugPrint('[NotificationService] Reconcile skipped: $e');
    }
  }

  void dispose() {
    _tokenRefreshSub?.cancel();
    _foregroundMsgSub?.cancel();
    _openedAppSub?.cancel();
    _incomingEventController.close();
  }
}
