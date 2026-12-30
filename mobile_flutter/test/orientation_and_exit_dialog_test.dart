import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/app_strings.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/utils/orientation_helper.dart';
import 'package:rower_race_mobile/core/widgets/exit_app_dialog.dart';
import 'package:rower_race_mobile/core/widgets/orientation_lock_button.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('OrientationHelper', () {
    test('defaults to locked landscape and ignores automatic 3D/modal overrides',
        () async {
      await OrientationHelper.initializeLocked();
      expect(OrientationHelper.isLocked, isTrue);
      expect(
        OrientationHelper.computePreferredOrientations(),
        [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      );

      OrientationHelper.set3DLandscapeDesired(false);
      expect(
        OrientationHelper.computePreferredOrientations(),
        [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      );

      OrientationHelper.enterFlexibleModal();
      expect(
        OrientationHelper.computePreferredOrientations(),
        [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      );
      OrientationHelper.exitFlexibleModal();
    });

    test('locks to portrait when explicitly requested', () async {
      await OrientationHelper.initializeLocked(Orientation.portrait);
      expect(OrientationHelper.isLocked, isTrue);
      expect(
        OrientationHelper.computePreferredOrientations(),
        [DeviceOrientation.portraitUp],
      );
    });

    test('unlocking allows all orientations and re-locking keeps landscape',
        () async {
      await OrientationHelper.setLocked(false);
      expect(OrientationHelper.isLocked, isFalse);
      expect(
        OrientationHelper.computePreferredOrientations(),
        [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      );

      await OrientationHelper.setLocked(
        true,
        currentOrientation: Orientation.landscape,
      );
      expect(OrientationHelper.isLocked, isTrue);
      expect(
        OrientationHelper.computePreferredOrientations(),
        [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      );
    });
  });

  group('OrientationLockButton', () {
    testWidgets('toggles icon between locked and unlocked states',
        (tester) async {
      await OrientationHelper.initializeLocked(Orientation.portrait);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: OrientationLockButton(
                  variant: OrientationLockButtonVariant.overlayIcon,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.screen_lock_rotation_rounded), findsOneWidget);
      await tester.tap(find.byType(OrientationLockButton));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.screen_rotation_rounded), findsOneWidget);
      expect(OrientationHelper.isLocked, isFalse);

      await tester.tap(find.byType(OrientationLockButton));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.screen_lock_rotation_rounded), findsOneWidget);
      expect(OrientationHelper.isLocked, isTrue);
    });
  });

  group('Exit app confirmation dialog & i18n', () {
    test('all 6 locales include exit and orientation keys', () {
      const keys = [
        'exit_app_title',
        'exit_app_message',
        'exit_app_cancel',
        'exit_app_confirm',
        'orientation_lock_tooltip',
        'orientation_unlock_tooltip',
      ];
      for (final lang in ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
        for (final key in keys) {
          final value = AppStrings.get(key, lang);
          expect(value, isNotEmpty, reason: 'Missing $key for $lang');
          expect(value, isNot(equals(key)), reason: 'Untranslated $key for $lang');
        }
      }
    });

    testWidgets('returns false on cancel and true on confirm', (tester) async {
      bool? lastResult;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      lastResult = await showExitAppConfirmationDialog(
                        context,
                        ref.read(i18nProvider.notifier),
                      );
                    },
                    child: const Text('OPEN'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      final logoFinder = find.byKey(const Key('exit_app_brand_logo'));
      expect(logoFinder, findsOneWidget);
      final logoWidget = tester.widget<Image>(logoFinder);
      expect(logoWidget.image, isA<AssetImage>());
      expect(
        (logoWidget.image as AssetImage).assetName,
        'assets/images/rowerrace-logo.png',
      );
      await tester.tap(find.byType(TextButton));
      await tester.pumpAndSettle();
      expect(lastResult, isFalse);

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ElevatedButton).last);
      await tester.pumpAndSettle();
      expect(lastResult, isTrue);
    });
  });
}
