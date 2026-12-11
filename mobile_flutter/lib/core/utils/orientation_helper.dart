import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Centralise les préférences d'orientation (`SystemChrome`) entre la vue 3D
/// (verrouillée en paysage) et les écrans/modales secondaires (qui autorisent
/// portrait et paysage et restaurent le paysage 3D à leur fermeture).
class OrientationHelper {
  static bool _wants3DLandscape = false;
  static int _flexibleModalCount = 0;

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

  static void set3DLandscapeDesired(bool desired) {
    if (_wants3DLandscape == desired) return;
    _wants3DLandscape = desired;
    _apply();
  }

  static void enterFlexibleModal() {
    _flexibleModalCount += 1;
    _apply();
  }

  static void exitFlexibleModal() {
    if (_flexibleModalCount > 0) {
      _flexibleModalCount -= 1;
    }
    _apply();
  }

  static void _apply() {
    final shouldLockLandscape = _wants3DLandscape && _flexibleModalCount == 0;
    SystemChrome.setPreferredOrientations(
      shouldLockLandscape ? _landscapeOrientations : _allOrientations,
    );
  }
}

/// Widget utilitaire déverrouillant portrait + paysage tant qu'il est monté,
/// puis restaurant l'orientation paysage 3D à sa fermeture.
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
