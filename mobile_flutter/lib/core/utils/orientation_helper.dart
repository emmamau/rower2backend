import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Centralise les préférences d'orientation (`SystemChrome`) de l'application.
///
/// Par défaut à chaque lancement, l'orientation est **verrouillée** (`isLocked == true`)
/// afin d'éviter les rotations involontaires pendant l'utilisation sur rameur.
/// Le choix explicite de l'utilisateur (verrouillé / déverrouillé) est prioritaire
/// sur les demandes automatiques de la vue 3D ou des modales secondaires.
class OrientationHelper {
  static bool _isLocked = true;
  static Orientation? _lockedMediaOrientation;
  static bool _wants3DLandscape = false;
  static int _flexibleModalCount = 0;

  static final ValueNotifier<bool> isLockedNotifier = ValueNotifier<bool>(true);

  static const List<DeviceOrientation> _portraitOrientations = [
    DeviceOrientation.portraitUp,
  ];

  static const List<DeviceOrientation> _landscapeOrientations = [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];

  static const List<DeviceOrientation> _allOrientations = [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];

  static bool get isLocked => _isLocked;

  static Orientation? get lockedMediaOrientation => _lockedMediaOrientation;

  /// Initialise l'orientation au démarrage en mode verrouillé sur l'orientation courante.
  static Future<void> initializeLocked([Orientation? initialOrientation]) async {
    _isLocked = true;
    isLockedNotifier.value = true;
    _lockedMediaOrientation = initialOrientation ?? _detectInitialOrientation();
    await _apply();
  }

  static Orientation _detectInitialOrientation() {
    try {
      final view = WidgetsBinding.instance.platformDispatcher.implicitView;
      if (view != null && view.physicalSize.width > view.physicalSize.height) {
        return Orientation.landscape;
      }
    } catch (_) {
      // Fallback portrait si la vue plateforme n'est pas encore disponible.
    }
    return Orientation.portrait;
  }

  /// Active ou désactive le verrouillage explicite d'orientation.
  /// Lorsqu'il est activé, l'orientation courante (`currentOrientation`) est figée.
  static Future<void> setLocked(
    bool locked, {
    Orientation? currentOrientation,
  }) async {
    _isLocked = locked;
    if (locked) {
      _lockedMediaOrientation =
          currentOrientation ?? _lockedMediaOrientation ?? _detectInitialOrientation();
    } else {
      _lockedMediaOrientation = null;
    }
    isLockedNotifier.value = locked;
    await _apply();
  }

  /// Bascule l'état verrouillé / déverrouillé en capturant l'orientation courante du contexte.
  static Future<bool> toggleLock(BuildContext context) async {
    final currentOrientation = MediaQuery.maybeOrientationOf(context);
    final nextLocked = !_isLocked;
    await setLocked(nextLocked, currentOrientation: currentOrientation);
    return nextLocked;
  }

  /// Conservé pour compatibilité : l'état explicite de verrouillage utilisateur reste prioritaire.
  static void set3DLandscapeDesired(bool desired) {
    if (_wants3DLandscape == desired) return;
    _wants3DLandscape = desired;
    _apply();
  }

  /// Conservé pour compatibilité : l'état explicite de verrouillage utilisateur reste prioritaire.
  static void enterFlexibleModal() {
    _flexibleModalCount += 1;
    _apply();
  }

  /// Conservé pour compatibilité : l'état explicite de verrouillage utilisateur reste prioritaire.
  static void exitFlexibleModal() {
    if (_flexibleModalCount > 0) {
      _flexibleModalCount -= 1;
    }
    _apply();
  }

  static List<DeviceOrientation> computePreferredOrientations() {
    if (!_isLocked) {
      return _allOrientations;
    }
    final lockedOrientation =
        _lockedMediaOrientation ?? _detectInitialOrientation();
    return lockedOrientation == Orientation.landscape
        ? _landscapeOrientations
        : _portraitOrientations;
  }

  static Future<void> _apply() async {
    final orientations = computePreferredOrientations();
    await SystemChrome.setPreferredOrientations(orientations);
  }
}

/// Contrôleur Riverpod synchronisé avec [OrientationHelper].
class OrientationLockController extends StateNotifier<bool> {
  OrientationLockController() : super(OrientationHelper.isLocked) {
    OrientationHelper.isLockedNotifier.addListener(_syncFromHelper);
  }

  void _syncFromHelper() {
    if (mounted && state != OrientationHelper.isLockedNotifier.value) {
      state = OrientationHelper.isLockedNotifier.value;
    }
  }

  Future<void> setLocked(bool locked, {Orientation? currentOrientation}) async {
    await OrientationHelper.setLocked(
      locked,
      currentOrientation: currentOrientation,
    );
    if (mounted) {
      state = OrientationHelper.isLocked;
    }
  }

  Future<void> toggle(BuildContext context) async {
    final nextLocked = await OrientationHelper.toggleLock(context);
    if (mounted) {
      state = nextLocked;
    }
  }

  @override
  void dispose() {
    OrientationHelper.isLockedNotifier.removeListener(_syncFromHelper);
    super.dispose();
  }
}

final orientationLockProvider =
    StateNotifierProvider<OrientationLockController, bool>(
  (ref) => OrientationLockController(),
);

/// Widget utilitaire conservé pour compatibilité avec les écrans/modales secondaires.
/// L'état de verrouillage explicite de l'utilisateur reste prioritaire.
class FlexibleOrientationWrapper extends StatefulWidget {
  final Widget child;

  const FlexibleOrientationWrapper({super.key, required this.child});

  @override
  State<FlexibleOrientationWrapper> createState() =>
      _FlexibleOrientationWrapperState();
}

class _FlexibleOrientationWrapperState
    extends State<FlexibleOrientationWrapper> {
  @override
  void initState() {
    super.initState();
    OrientationHelper.enterFlexibleModal();
  }

  @override
  void dispose() {
    OrientationHelper.exitFlexibleModal();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
