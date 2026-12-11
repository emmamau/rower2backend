import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/features/race/widgets/post_race_conversion_screen.dart';

void main() {
  group('resolvePostRaceConversionType', () {
    test('triggers guest registration after first non-DNF race for guests', () {
      expect(
        resolvePostRaceConversionType(
          isAuthenticatedMember: false,
          isSubscriber: false,
          isAdmin: false,
          isDnf: false,
          hasSeenGuestPrompt: false,
          hasSeenFreemiumPrompt: false,
        ),
        PostRaceConversionType.guestRegister,
      );
    });

    test('triggers freemium subscription prompt after first race for non-subscribers', () {
      expect(
        resolvePostRaceConversionType(
          isAuthenticatedMember: true,
          isSubscriber: false,
          isAdmin: false,
          isDnf: false,
          hasSeenGuestPrompt: false,
          hasSeenFreemiumPrompt: false,
        ),
        PostRaceConversionType.freemiumSubscribe,
      );
    });

    test('skips conversion for subscribers, admins, DNF, or already-prompted users', () {
      expect(
        resolvePostRaceConversionType(
          isAuthenticatedMember: true,
          isSubscriber: true,
          isAdmin: false,
          isDnf: false,
          hasSeenGuestPrompt: false,
          hasSeenFreemiumPrompt: false,
        ),
        isNull,
      );
      expect(
        resolvePostRaceConversionType(
          isAuthenticatedMember: true,
          isSubscriber: false,
          isAdmin: true,
          isDnf: false,
          hasSeenGuestPrompt: false,
          hasSeenFreemiumPrompt: false,
        ),
        isNull,
      );
      expect(
        resolvePostRaceConversionType(
          isAuthenticatedMember: false,
          isSubscriber: false,
          isAdmin: false,
          isDnf: true,
          hasSeenGuestPrompt: false,
          hasSeenFreemiumPrompt: false,
        ),
        isNull,
      );
      expect(
        resolvePostRaceConversionType(
          isAuthenticatedMember: false,
          isSubscriber: false,
          isAdmin: false,
          isDnf: false,
          hasSeenGuestPrompt: true,
          hasSeenFreemiumPrompt: false,
        ),
        isNull,
      );
    });
  });
}
