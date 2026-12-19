import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/navigation/deep_link_service.dart';

void main() {
  group('parseAppDeepLink', () {
    test('parses private room App Link with code, pin and email', () {
      final target = parseAppDeepLink(
        Uri.parse('https://rowerrace.com/app/r/krm-wzx-qpl?pin=4829&email=bob%40example.com'),
      );
      expect(target, isNotNull);
      expect(target!.route, AppDeepLinkRoute.room);
      expect(target.code, 'krm-wzx-qpl');
      expect(target.pin, '4829');
      expect(target.email, 'bob@example.com');
      expect(target.requiresAuth, isFalse);
    });

    test('parses duel challenge App Link with challengeId, code, pin and email', () {
      final target = parseAppDeepLink(
        Uri.parse(
          'https://rowerrace.com/app/duels/duel_42?code=abc-def-ghi&pin=1234&email=op%40test.com',
        ),
      );
      expect(target, isNotNull);
      expect(target!.route, AppDeepLinkRoute.duelChallenge);
      expect(target.challengeId, 'duel_42');
      expect(target.code, 'abc-def-ghi');
      expect(target.pin, '1234');
      expect(target.email, 'op@test.com');
      expect(target.requiresAuth, isTrue);
    });

    test('parses duel invite App Link with code, duelInviteToken, email and pin', () {
      final target = parseAppDeepLink(
        Uri.parse(
          'https://rowerrace.com/app/r/abc-def-ghi?duelInviteToken=tok1&email=new%40test.com&pin=7777',
        ),
      );
      expect(target, isNotNull);
      expect(target!.route, AppDeepLinkRoute.room);
      expect(target.code, 'abc-def-ghi');
      expect(target.inviteToken, 'tok1');
      expect(target.email, 'new@test.com');
      expect(target.pin, '7777');
      expect(target.requiresAuth, isFalse);
    });

    test('parses reset-password App Link with URL-encoded token', () {
      final target = parseAppDeepLink(
        Uri.parse('https://rowerrace.com/app/reset-password?token=abc%2B123%3Dtok'),
      );
      expect(target, isNotNull);
      expect(target!.route, AppDeepLinkRoute.resetPassword);
      expect(target.token, 'abc+123=tok');
      expect(target.requiresAuth, isFalse);
    });

    test('rejects reset-password without token', () {
      final target = parseAppDeepLink(
        Uri.parse('https://rowerrace.com/app/reset-password'),
      );
      expect(target, isNull);
    });

    test('parses account, subscription, leaderboard, duels and home routes', () {
      expect(
        parseAppDeepLink(Uri.parse('https://rowerrace.com/app/account'))?.route,
        AppDeepLinkRoute.account,
      );
      expect(
        parseAppDeepLink(Uri.parse('https://rowerrace.com/app/subscription'))?.route,
        AppDeepLinkRoute.subscription,
      );
      expect(
        parseAppDeepLink(Uri.parse('https://rowerrace.com/app/leaderboard'))?.route,
        AppDeepLinkRoute.leaderboard,
      );
      expect(
        parseAppDeepLink(Uri.parse('https://rowerrace.com/app/duels'))?.route,
        AppDeepLinkRoute.duels,
      );
      expect(
        parseAppDeepLink(Uri.parse('https://rowerrace.com/app/home'))?.route,
        AppDeepLinkRoute.home,
      );
    });

    test('ignores unrelated external hosts and non-http schemes', () {
      expect(parseAppDeepLink(Uri.parse('https://evil.example.com/app/account')), isNull);
      expect(parseAppDeepLink(Uri.parse('mailto:test@rowerrace.com')), isNull);
    });
  });
}
