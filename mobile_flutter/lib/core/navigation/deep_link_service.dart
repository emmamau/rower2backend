import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/account/screens/account_screen.dart';
import '../../features/account/screens/leaderboard_screen.dart';
import '../../features/friends/screens/friends_screen.dart';
import '../../features/account/screens/subscription_screen.dart';
import '../../features/auth/controllers/auth_controller.dart';
import '../../features/auth/widgets/login_modal.dart';
import '../../features/auth/widgets/reset_password_dialog.dart';
import '../../features/private_rooms/models/pin_join_helper.dart';
import '../../features/private_rooms/screens/private_room_manager_screen.dart';
import '../../features/race/controllers/race_controller.dart';
import '../../features/race/screens/race_screen.dart';
import '../localization/i18n_service.dart';
import '../network/api_client.dart';
import '../notifications/reminder_scheduler_logic.dart';

/// Clé de navigation globale permettant le routage direct depuis un Deep Link
/// à froid, à chaud ou juste après authentification.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

enum AppDeepLinkRoute {
  home,
  room,
  duels,
  duelChallenge,
  resetPassword,
  account,
  subscription,
  leaderboard,
  friends,
}

class AppDeepLinkTarget {
  final AppDeepLinkRoute route;
  final String? code;
  final String? pin;
  final String? challengeId;
  final String? email;
  final String? inviteToken;
  final String? token;
  final Map<String, String> query;

  const AppDeepLinkTarget({
    required this.route,
    this.code,
    this.pin,
    this.challengeId,
    this.email,
    this.inviteToken,
    this.token,
    this.query = const {},
  });

  bool get requiresAuth =>
      route == AppDeepLinkRoute.duels ||
      route == AppDeepLinkRoute.duelChallenge ||
      route == AppDeepLinkRoute.account ||
      route == AppDeepLinkRoute.friends ||
      route == AppDeepLinkRoute.subscription;
}

String? _nonEmpty(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  return t.isEmpty ? null : t;
}

/// Parseur pur et testable pour toutes les URLs Android App Links `/app/...`
/// (et les liens directs `/r/:code` ou `/reset-password` si transmis à l'app).
AppDeepLinkTarget? parseAppDeepLink(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;

  final host = uri.host.toLowerCase();
  if (host.isNotEmpty && host != 'rowerrace.com' && !host.endsWith('.rowerrace.com')) {
    return null;
  }

  final rawSegments = uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
  final segments = (rawSegments.isNotEmpty && rawSegments.first.toLowerCase() == 'app')
      ? rawSegments.sublist(1)
      : rawSegments;

  final q = uri.queryParameters;
  final pinRaw = _nonEmpty(q['pin']);
  final pin = pinRaw != null ? normalizePinCode(pinRaw) : null;
  final email = _nonEmpty(q['email']);
  final inviteToken = _nonEmpty(q['duelInviteToken']);
  final duelChallengeQuery = _nonEmpty(q['duelChallenge']);
  final token = _nonEmpty(q['token']);
  final codeQuery = _nonEmpty(q['code']);

  if (segments.isEmpty) {
    return const AppDeepLinkTarget(route: AppDeepLinkRoute.home);
  }

  final first = segments.first.toLowerCase();

  if (first == 'home') {
    return const AppDeepLinkTarget(route: AppDeepLinkRoute.home);
  }

  if (first == 'r' || first == 'salon') {
    final code = segments.length >= 2 ? _nonEmpty(segments[1]) : codeQuery;
    if (duelChallengeQuery != null) {
      return AppDeepLinkTarget(
        route: AppDeepLinkRoute.duelChallenge,
        code: code,
        pin: pin,
        challengeId: duelChallengeQuery,
        email: email,
      );
    }
    return AppDeepLinkTarget(
      route: AppDeepLinkRoute.room,
      code: code,
      pin: pin,
      email: email,
      inviteToken: inviteToken,
    );
  }

  if (first == 'duels') {
    if (segments.length >= 2 && _nonEmpty(segments[1]) != null) {
      return AppDeepLinkTarget(
        route: AppDeepLinkRoute.duelChallenge,
        challengeId: _nonEmpty(segments[1]),
        code: codeQuery,
        pin: pin,
        email: email,
      );
    }
    return AppDeepLinkTarget(
      route: AppDeepLinkRoute.duels,
      code: codeQuery,
      pin: pin,
      email: email,
    );
  }

  if (first == 'reset-password') {
    if (token == null) return null;
    return AppDeepLinkTarget(
      route: AppDeepLinkRoute.resetPassword,
      token: token,
    );
  }

  if (first == 'account') {
    return const AppDeepLinkTarget(route: AppDeepLinkRoute.account);
  }

  if (first == 'subscription') {
    return const AppDeepLinkTarget(route: AppDeepLinkRoute.subscription);
  }

  if (first == 'leaderboard') {
    return const AppDeepLinkTarget(route: AppDeepLinkRoute.leaderboard);
  }

  if (first == 'friends') {
    final tab = qp['tab']?.trim().toLowerCase();
    return AppDeepLinkTarget(
      route: AppDeepLinkRoute.friends,
      token: tab,
    );
  }

  return null;
}

class DeepLinkState {
  final AppDeepLinkTarget? pendingTarget;
  final bool isReadyForNavigation;

  const DeepLinkState({
    this.pendingTarget,
    this.isReadyForNavigation = false,
  });

  DeepLinkState copyWith({
    AppDeepLinkTarget? pendingTarget,
    bool clearPending = false,
    bool? isReadyForNavigation,
  }) {
    return DeepLinkState(
      pendingTarget: clearPending ? null : (pendingTarget ?? this.pendingTarget),
      isReadyForNavigation: isReadyForNavigation ?? this.isReadyForNavigation,
    );
  }
}

final deepLinkProvider = StateNotifierProvider<DeepLinkNotifier, DeepLinkState>((ref) {
  return DeepLinkNotifier(ref);
});

class DeepLinkNotifier extends StateNotifier<DeepLinkState> {
  final Ref _ref;
  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSub;
  bool _initialized = false;
  bool _isHandling = false;

  DeepLinkNotifier(this._ref) : super(const DeepLinkState());

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        _enqueueUri(initialUri);
      }
    } catch (err) {
      debugPrint('[DeepLink] Erreur lecture lien initial: $err');
    }

    _linkSub = _appLinks.uriLinkStream.listen(
      (uri) => _enqueueUri(uri),
      onError: (err) => debugPrint('[DeepLink] Erreur stream liens: $err'),
    );
  }

  void _enqueueUri(Uri uri) {
    final target = parseAppDeepLink(uri);
    if (target == null) return;
    state = state.copyWith(pendingTarget: target);
    if (state.isReadyForNavigation) {
      unawaited(consumePendingIfReady());
    }
  }

  /// Route un clic sur une notification push ou un rappel local (-30 min)
  /// vers le salon privé / duel concerné ou affiche une alerte claire d'annulation.
  void handleNotificationPayload(NotificationPayload payload) {
    final query = <String, String>{};
    if (payload.pin != null && payload.pin!.isNotEmpty) {
      query['pin'] = payload.pin!;
    }
    if (payload.duelId != null && payload.duelId!.isNotEmpty) {
      query['duelChallenge'] = payload.duelId!;
    }
    if (payload.isCancellation) {
      query['cancelled'] = '1';
      if (payload.title != null && payload.title!.isNotEmpty) {
        query['title'] = payload.title!;
      }
      if (payload.hostName != null && payload.hostName!.isNotEmpty) {
        query['host'] = payload.hostName!;
      }
    }

    final AppDeepLinkTarget target;
    if (payload.isCancellation) {
      target = AppDeepLinkTarget(
        route: payload.isDuel ? AppDeepLinkRoute.duels : AppDeepLinkRoute.room,
        code: payload.isDuel ? null : '',
        challengeId: payload.duelId,
        query: query,
      );
    } else if (payload.eventType == PushNotificationEventType.invitationDuel ||
        payload.eventType == PushNotificationEventType.reminderDuel) {
      target = AppDeepLinkTarget(
        route: AppDeepLinkRoute.duelChallenge,
        code: payload.roomCode ?? payload.roomId,
        pin: payload.pin,
        challengeId: payload.duelId,
        query: query,
      );
    } else {
      target = AppDeepLinkTarget(
        route: AppDeepLinkRoute.room,
        code: payload.roomCode ?? payload.roomId,
        pin: payload.pin,
        query: query,
      );
    }

    state = state.copyWith(pendingTarget: target);
    if (state.isReadyForNavigation) {
      unawaited(consumePendingIfReady());
    }
  }

  void markShellReady() {
    if (!state.isReadyForNavigation) {
      state = state.copyWith(isReadyForNavigation: true);
    }
    unawaited(consumePendingIfReady());
  }

  Future<void> consumePendingIfReady() async {
    if (_isHandling) return;
    final target = state.pendingTarget;
    final nav = rootNavigatorKey.currentState;
    if (target == null || nav == null || !state.isReadyForNavigation) return;

    _isHandling = true;
    state = state.copyWith(clearPending: true);

    try {
      await _navigateToTarget(target, nav);
    } finally {
      _isHandling = false;
    }
  }

  Future<void> _navigateToTarget(AppDeepLinkTarget target, NavigatorState nav) async {
    final context = nav.context;
    var user = _ref.read(authControllerProvider).valueOrNull;

    // Si la route exige un compte connecté, ouvrir LoginModal puis reprendre la navigation
    if (target.requiresAuth && user == null) {
      final loggedIn = await LoginModal.show(
        context,
        initialTab: AuthModalTab.login,
      );
      if (loggedIn != true || !nav.mounted) return;
      user = _ref.read(authControllerProvider).valueOrNull;
      if (user == null) return;
    }

    switch (target.route) {
      case AppDeepLinkRoute.home:
        return;

      case AppDeepLinkRoute.account:
        nav.push(MaterialPageRoute(builder: (_) => const AccountScreen()));
        return;

      case AppDeepLinkRoute.subscription:
        nav.push(MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
        return;

      case AppDeepLinkRoute.leaderboard:
        nav.push(MaterialPageRoute(builder: (_) => const LeaderboardScreen()));
        return;

      case AppDeepLinkRoute.friends:
        final tabIdx = target.token == 'received'
            ? 1
            : (target.token == 'sent' ? 2 : 0);
        nav.push(
          MaterialPageRoute(
            builder: (_) => FriendsScreen(initialTabIndex: tabIdx),
          ),
        );
        return;

      case AppDeepLinkRoute.resetPassword:
        if (target.token != null && nav.mounted) {
          await ResetPasswordDialog.show(context, token: target.token!);
        }
        return;

      case AppDeepLinkRoute.duels:
      case AppDeepLinkRoute.duelChallenge:
        nav.push(
          MaterialPageRoute(
            builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 3),
          ),
        );
        if (target.query['cancelled'] == '1' && nav.mounted) {
          final i18n = _ref.read(i18nProvider.notifier);
          final name = target.query['host'] ?? '';
          ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
            SnackBar(
              content: Text(
                i18n.t(
                  'notif_duel_cancelled_body',
                  {'name': name.isEmpty ? 'RowerRace' : name},
                ),
              ),
              duration: const Duration(seconds: 5),
            ),
          );
        }
        return;

      case AppDeepLinkRoute.room:
        if (target.query['cancelled'] == '1') {
          nav.push(
            MaterialPageRoute(
              builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 2),
            ),
          );
          if (nav.mounted) {
            final i18n = _ref.read(i18nProvider.notifier);
            final title = target.query['title'] ?? 'RowerRace';
            ScaffoldMessenger.maybeOf(nav.context)?.showSnackBar(
              SnackBar(
                content: Text(
                  i18n.t('notif_room_cancelled_body', {'title': title}),
                ),
                duration: const Duration(seconds: 5),
              ),
            );
          }
          return;
        }
        await _handleRoomTarget(target, nav);
        return;
    }
  }

  Future<void> _handleRoomTarget(AppDeepLinkTarget target, NavigatorState nav) async {
    final codeOrPin = target.code ?? target.pin ?? '';
    final user = _ref.read(authControllerProvider).valueOrNull;
    final i18n = _ref.read(i18nProvider.notifier);

    if (codeOrPin.isEmpty) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 2),
        ),
      );
      return;
    }

    // Tentative de résolution/entrée automatique via code ou PIN si connecté
    if (user != null) {
      try {
        final api = _ref.read(apiClientProvider);
        final res = await api.joinRoom(
          code: target.code ?? target.pin!,
          pin: target.pin,
          userId: user.id,
          userName: user.displayPseudo,
          deviceToken: user.deviceToken,
          openOnly: true,
        );
        if (res.data is Map) {
          final data = Map<String, dynamic>.from(res.data as Map);
          final parsed = parsePinJoinResult(data);
          final roomId = parsed.roomId.isNotEmpty ? parsed.roomId : codeOrPin;
          if (!nav.mounted) return;

          if (parsed.isImmediate) {
            nav.push(
              MaterialPageRoute(
                builder: (_) => RaceScreen(
                  mode: RaceEntryMode.privateRoom,
                  roomId: roomId,
                  targetDistance: parsed.targetDistance.toDouble(),
                ),
              ),
            );
            return;
          }

          nav.push(
            MaterialPageRoute(
              builder: (_) => const PrivateRoomManagerScreen(initialTabIndex: 2),
            ),
          );
          return;
        }
      } catch (err) {
        debugPrint('[DeepLink] Résolution salon échouée ($codeOrPin): $err');
        if (nav.mounted) {
          ScaffoldMessenger.of(nav.context).showSnackBar(
            SnackBar(content: Text(i18n.t('deeplink_room_open_fallback'))),
          );
        }
      }
    }

    if (!nav.mounted) return;
    nav.push(
      MaterialPageRoute(
        builder: (_) => RaceScreen(
          mode: RaceEntryMode.privateRoom,
          roomId: codeOrPin,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    super.dispose();
  }
}
