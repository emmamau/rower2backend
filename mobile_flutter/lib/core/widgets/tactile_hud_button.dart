import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Bouton HUD ergonomique (>= 48x48 dp) avec feedback immédiat (scale + haptique + halo).
class TactileHudButton extends StatefulWidget {
  final String? iconText;
  final IconData? iconData;
  final String label;
  final bool active;
  final Color? accentColor;
  final double opacity;
  final String? tooltip;
  final VoidCallback? onTap;

  const TactileHudButton({
    super.key,
    this.iconText,
    this.iconData,
    this.label = '',
    this.active = false,
    this.accentColor,
    this.opacity = 1.0,
    this.tooltip,
    required this.onTap,
  });

  @override
  State<TactileHudButton> createState() => _TactileHudButtonState();
}

class _TactileHudButtonState extends State<TactileHudButton> {
  bool _pressed = false;
  bool _flash = false;
  Timer? _tapTimer;

  @override
  void dispose() {
    _tapTimer?.cancel();
    super.dispose();
  }

  void _handleTap() {
    if (widget.onTap == null) return;
    HapticFeedback.lightImpact();
    setState(() => _flash = true);
    _tapTimer?.cancel();
    _tapTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      setState(() => _flash = false);
    });
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor ?? AppColors.cyan;
    final enabled = widget.onTap != null;
    final highlighted = widget.active || _flash;

    Widget button = Opacity(
      opacity: enabled ? widget.opacity : 0.45,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: enabled ? _handleTap : null,
        child: AnimatedScale(
          scale: _pressed ? 0.92 : 1.0,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: EdgeInsets.symmetric(
                horizontal: widget.label.isEmpty ? 12 : 14,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: _flash
                    ? accent.withOpacity(0.36)
                    : (highlighted
                        ? accent.withOpacity(0.22)
                        : const Color(0xFF060D1D).withOpacity(0.75)),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: highlighted ? accent : Colors.white30,
                  width: _flash ? 1.8 : 1.2,
                ),
                boxShadow: highlighted
                    ? [
                        BoxShadow(
                          color: accent.withOpacity(0.24),
                          blurRadius: 10,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.iconData != null)
                    Icon(
                      widget.iconData,
                      color: highlighted ? accent : Colors.white,
                      size: 20,
                    )
                  else if (widget.iconText != null)
                    Text(
                      widget.iconText!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  if (widget.label.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      widget.label,
                      style: TextStyle(
                        color: highlighted ? accent : Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }

    return button;
  }
}
