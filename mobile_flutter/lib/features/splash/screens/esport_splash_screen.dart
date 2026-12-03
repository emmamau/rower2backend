import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../home/screens/home_screen.dart';

/// Écran de lancement Esport (3 secondes) avant d'afficher [HomeScreen].
class EsportSplashScreen extends StatefulWidget {
  const EsportSplashScreen({super.key});

  @override
  State<EsportSplashScreen> createState() => _EsportSplashScreenState();
}

class _EsportSplashScreenState extends State<EsportSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _navigateToHome();
        }
      })
      ..forward();
  }

  void _navigateToHome() {
    if (!mounted || _navigated) return;
    _navigated = true;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 550),
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 1.04, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _statusLabel(double t) {
    if (t < 0.40) return 'INITIALIZING RACE ENGINE...';
    if (t < 0.78) return 'SYNCING FTMS TELEMETRY...';
    return 'READY TO ROW';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final shortestSide =
              math.min(constraints.maxWidth, constraints.maxHeight);
          final isCompact = constraints.maxHeight < 460;
          final logoSize = (shortestSide * (isCompact ? 0.34 : 0.40))
              .clamp(110.0, 210.0);

          return AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;

              // Entrée du logo : impact rapide + léger rebond
              final logoIntro = CurvedAnimation(
                parent: _controller,
                curve: const Interval(0.05, 0.36, curve: Curves.easeOutBack),
              ).value;
              final logoOpacity = CurvedAnimation(
                parent: _controller,
                curve: const Interval(0.04, 0.24, curve: Curves.easeOut),
              ).value;

              // Apparition du badge ESPORT ROWING
              final badgeProgress = CurvedAnimation(
                parent: _controller,
                curve: const Interval(0.26, 0.48, curve: Curves.easeOutCubic),
              ).value;

              // Progression de la barre HUD (0 -> 100%)
              final barProgress = CurvedAnimation(
                parent: _controller,
                curve: const Interval(0.18, 0.95, curve: Curves.easeInOutCubic),
              ).value;

              // Pulsation néon continue
              final pulse = 0.5 + 0.5 * math.sin(t * math.pi * 6);

              return Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Fond Cyber-Régate HUD (grille + lignes de vitesse + scanline)
                  CustomPaint(
                    painter: _EsportHudBackgroundPainter(progress: t),
                  ),

                  // 2. Contenu central (Logo + Badge + Barre HUD)
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Spacer(flex: 2),

                          // Logo + viseur HUD + halo néon
                          Opacity(
                            opacity: logoOpacity,
                            child: Transform.scale(
                              scale: 0.72 + 0.28 * logoIntro,
                              child: SizedBox(
                                width: logoSize + 44,
                                height: logoSize + 44,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    // Halo lumineux cyan / magenta
                                    Container(
                                      width: logoSize * 0.92,
                                      height: logoSize * 0.92,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppColors.cyan.withOpacity(
                                              0.22 + 0.18 * pulse,
                                            ),
                                            blurRadius: 38 + 16 * pulse,
                                            spreadRadius: 4,
                                          ),
                                          BoxShadow(
                                            color: AppColors.red.withOpacity(
                                              0.14 + 0.12 * (1 - pulse),
                                            ),
                                            blurRadius: 46,
                                            spreadRadius: 2,
                                          ),
                                        ],
                                      ),
                                    ),

                                    // Viseur / brackets HUD animés
                                    CustomPaint(
                                      size: Size(logoSize + 44, logoSize + 44),
                                      painter: _HudReticlePainter(
                                        progress: t,
                                        pulse: pulse,
                                      ),
                                    ),

                                    // Image officielle rowerrace-logo.png
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(22),
                                      child: Image.asset(
                                        'assets/images/rowerrace-logo.png',
                                        width: logoSize,
                                        height: logoSize,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          SizedBox(height: isCompact ? 14 : 24),

                          // Badge ESPORT ROWING
                          Opacity(
                            opacity: badgeProgress,
                            child: Transform.translate(
                              offset: Offset(0, 14 * (1 - badgeProgress)),
                              child: _EsportBadge(pulse: pulse),
                            ),
                          ),

                          const Spacer(flex: 2),

                          // Barre de progression HUD + statut technique
                          Opacity(
                            opacity: CurvedAnimation(
                              parent: _controller,
                              curve: const Interval(0.14, 0.32),
                            ).value,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 360),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        _statusLabel(t),
                                        style: const TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 1.5,
                                        ),
                                      ),
                                      Text(
                                        '${(barProgress * 100).round()}%',
                                        style: const TextStyle(
                                          color: AppColors.cyan,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.0,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  _EsportProgressBar(progress: barProgress),
                                ],
                              ),
                            ),
                          ),

                          SizedBox(height: isCompact ? 16 : 32),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _EsportBadge extends StatelessWidget {
  final double pulse;

  const _EsportBadge({required this.pulse});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surface.withOpacity(0.85),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: AppColors.cyan.withOpacity(0.65),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.cyan.withOpacity(0.18),
            blurRadius: 14,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Color.lerp(AppColors.red, AppColors.cyan, pulse),
              boxShadow: [
                BoxShadow(
                  color: AppColors.red.withOpacity(0.7),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          const Text(
            'ESPORT ROWING',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 2.8,
            ),
          ),
        ],
      ),
    );
  }
}

class _EsportProgressBar extends StatelessWidget {
  final double progress;

  const _EsportProgressBar({required this.progress});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 6,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: AppColors.cyan.withOpacity(0.28),
          width: 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: progress.clamp(0.0, 1.0),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppColors.red,
                  AppColors.cyan,
                  AppColors.yellow,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EsportHudBackgroundPainter extends CustomPainter {
  final double progress;

  const _EsportHudBackgroundPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Halo d'ambiance profond
    final bgShader = RadialGradient(
      center: Alignment.center,
      radius: 0.85,
      colors: [
        AppColors.surface.withOpacity(0.55),
        AppColors.background,
      ],
    ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..shader = bgShader);

    // Grille HUD subtile avec léger défilement horizontal
    final gridPaint = Paint()
      ..color = AppColors.cyan.withOpacity(0.06)
      ..strokeWidth = 1;
    const step = 38.0;
    final offsetX = (progress * step * 2) % step;
    for (double x = -step + offsetX; x < w + step; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, h), gridPaint);
    }
    for (double y = 0; y < h; y += step) {
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }

    // Lignes de vitesse horizontales (effet sillage / course)
    const streakCount = 12;
    for (int i = 0; i < streakCount; i++) {
      final seed = i * 0.6180339;
      final y = ((seed * 1.7) % 1.0) * h;
      final speed = 1.4 + (i % 4) * 0.55;
      final length = 60.0 + (i % 5) * 38.0;
      final headX = ((progress * speed + seed) % 1.35) * (w + length) - length;
      final isCyan = i % 3 != 0;
      final baseColor = isCyan ? AppColors.cyan : AppColors.red;

      final streakRect = Rect.fromLTWH(headX, y, length, 1.8);
      final paint = Paint()
        ..shader = LinearGradient(
          colors: [
            baseColor.withOpacity(0.0),
            baseColor.withOpacity(0.45),
            baseColor.withOpacity(0.0),
          ],
        ).createShader(streakRect);

      canvas.drawRect(streakRect, paint);
    }

    // Scanline verticale douce
    final scanY = ((progress * 1.2) % 1.0) * h;
    final scanRect = Rect.fromLTWH(0, scanY - 18, w, 36);
    canvas.drawRect(
      scanRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.cyan.withOpacity(0.0),
            AppColors.cyan.withOpacity(0.08),
            AppColors.cyan.withOpacity(0.0),
          ],
        ).createShader(scanRect),
    );
  }

  @override
  bool shouldRepaint(covariant _EsportHudBackgroundPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

class _HudReticlePainter extends CustomPainter {
  final double progress;
  final double pulse;

  const _HudReticlePainter({
    required this.progress,
    required this.pulse,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 4;

    // Anneau extérieur segmenté en rotation
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..color = AppColors.cyan.withOpacity(0.45 + 0.25 * pulse);

    final startAngle = progress * math.pi * 1.5;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(rect, startAngle, math.pi * 0.42, false, ringPaint);
    canvas.drawArc(
      rect,
      startAngle + math.pi,
      math.pi * 0.42,
      false,
      ringPaint..color = AppColors.red.withOpacity(0.55),
    );

    // Brackets d'angle HUD aux 4 coins
    final bracketPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = AppColors.cyan.withOpacity(0.75);

    const cornerLen = 14.0;
    const inset = 6.0;
    final left = inset;
    final right = size.width - inset;
    final top = inset;
    final bottom = size.height - inset;

    // Haut-gauche
    canvas.drawPath(
      Path()
        ..moveTo(left, top + cornerLen)
        ..lineTo(left, top)
        ..lineTo(left + cornerLen, top),
      bracketPaint,
    );
    // Haut-droite
    canvas.drawPath(
      Path()
        ..moveTo(right - cornerLen, top)
        ..lineTo(right, top)
        ..lineTo(right, top + cornerLen),
      bracketPaint,
    );
    // Bas-gauche
    canvas.drawPath(
      Path()
        ..moveTo(left, bottom - cornerLen)
        ..lineTo(left, bottom)
        ..lineTo(left + cornerLen, bottom),
      bracketPaint,
    );
    // Bas-droite
    canvas.drawPath(
      Path()
        ..moveTo(right - cornerLen, bottom)
        ..lineTo(right, bottom)
        ..lineTo(right, bottom - cornerLen),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _HudReticlePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.pulse != pulse;
  }
}
