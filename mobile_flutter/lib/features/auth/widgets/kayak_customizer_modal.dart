import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../race/models/regatta_preferences.dart';
import '../controllers/auth_controller.dart';

class KayakCustomizerModal extends ConsumerStatefulWidget {
  final bool isPostRegisterOnboarding;

  const KayakCustomizerModal({
    super.key,
    this.isPostRegisterOnboarding = false,
  });

  static Future<bool?> show(
    BuildContext context, {
    bool isPostRegisterOnboarding = false,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => KayakCustomizerModal(
        isPostRegisterOnboarding: isPostRegisterOnboarding,
      ),
    );
  }

  @override
  ConsumerState<KayakCustomizerModal> createState() => _KayakCustomizerModalState();
}

class _KayakCustomizerModalState extends ConsumerState<KayakCustomizerModal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;

  late Color _hullColor;
  late Color _bladeColor;
  late Color _glowColor;
  late KayakPattern _pattern;

  bool _isSaving = false;
  String? _errorMessage;

  static const List<Color> _presetColors = [
    Color(0xFF00E5FF), // Cyan Néon
    Color(0xFF0055FF), // Bleu Royal
    Color(0xFFFF0055), // Rouge Racing
    Color(0xFFFF6600), // Orange Éclair
    Color(0xFFFFE600), // Or Vainqueur
    Color(0xFF39FF14), // Vert Émeraude
    Color(0xFFB026FF), // Violet Pulsar
    Color(0xFF1A1F2C), // Noir Carbone
    Color(0xFFFFFFFF), // Blanc Pur
  ];

  @override
  void initState() {
    super.initState();
    final current = ref.read(authControllerProvider).valueOrNull?.kayakCustomization ??
        const KayakCustomization();
    _hullColor = current.hullColor;
    _bladeColor = current.bladeColor;
    _glowColor = current.glowColor;
    _pattern = current.pattern;

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final isFr = ref.read(i18nProvider) == 'fr';
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final custom = KayakCustomization(
        hullColor: _hullColor,
        bladeColor: _bladeColor,
        pattern: _pattern,
        glowColor: _glowColor,
      );
      await ref.read(authControllerProvider.notifier).updateKayakCustomization(custom);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isFr ? 'Kayak enregistré avec succès !' : 'Kayak saved successfully!'),
            backgroundColor: AppColors.green,
          ),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      String msg = e.toString().replaceAll('Exception:', '').trim();
      if (e is DioException) {
        final data = e.response?.data;
        if (data is Map && (data['message'] ?? data['error']) != null) {
          msg = (data['message'] ?? data['error']).toString();
        } else {
          msg = isFr ? 'Erreur réseau lors de la sauvegarde.' : 'Network error while saving.';
        }
      }
      setState(() {
        _errorMessage = msg;
        _isSaving = false;
      });
    }
  }

  Future<void> _pickCustomColor({
    required Color initialColor,
    required ValueChanged<Color> onSelected,
    required String title,
  }) async {
    final picked = await showDialog<Color>(
      context: context,
      builder: (_) => _HsvColorPickerDialog(
        title: title,
        initialColor: initialColor,
      ),
    );
    if (picked != null && mounted) {
      onSelected(picked);
    }
  }

  String _patternLabel(KayakPattern p, bool isFr) {
    switch (p) {
      case KayakPattern.solid:
        return isFr ? '🎨 Uni' : '🎨 Solid';
      case KayakPattern.racingStripe:
        return isFr ? '⚡ Bande Racing' : '⚡ Racing Stripe';
      case KayakPattern.dualTone:
        return isFr ? '🌗 Bi-ton' : '🌗 Dual-Tone';
      case KayakPattern.gradient:
        return isFr ? '🌈 Dégradé' : '🌈 Gradient';
    }
  }

  String _patternDesc(KayakPattern p, bool isFr) {
    switch (p) {
      case KayakPattern.solid:
        return isFr ? 'Couleur uniforme épurée' : 'Clean uniform color';
      case KayakPattern.racingStripe:
        return isFr ? 'Ligne centrale sportive' : 'Sporty center stripe';
      case KayakPattern.dualTone:
        return isFr ? 'Coque & flancs contrastés' : 'Contrasting hull & flanks';
      case KayakPattern.gradient:
        return isFr ? 'Fusion coque vers aura' : 'Hull to glow gradient';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final media = MediaQuery.of(context);

    return Container(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: media.viewInsets.bottom + 20,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AppColors.cyan, width: 1.5)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(Icons.kayaking, color: AppColors.cyan, size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isFr ? 'Personnalisation du Kayak' : 'Kayak Customizer',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppColors.cyan,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close, color: Colors.white54),
                ),
              ],
            ),

            if (widget.isPostRegisterOnboarding) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.cyan.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.cyan.withOpacity(0.35)),
                ),
                child: Row(
                  children: [
                    const Text('🎉', style: TextStyle(fontSize: 24)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isFr ? 'Bienvenue sur RowerRace !' : 'Welcome to RowerRace!',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isFr
                                ? 'Personnalisez votre kayak avant votre première régate.'
                                : 'Customize your kayak before your first regatta.',
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 4),
              Text(
                isFr
                    ? 'Choisissez le motif et les couleurs de votre kayak en régate.'
                    : 'Choose your kayak pattern and colors for live regattas.',
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],

            const SizedBox(height: 14),

            // Aperçu animé 2D du kayak
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF071121),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _glowColor.withOpacity(0.45)),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isFr ? '✨ APERÇU EN DIRECT' : '✨ LIVE PREVIEW',
                          style: const TextStyle(
                            color: AppColors.cyan,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                          ),
                        ),
                        Text(
                          _patternLabel(_pattern, isFr),
                          style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(15)),
                    child: SizedBox(
                      height: 115,
                      width: double.infinity,
                      child: AnimatedBuilder(
                        animation: _animController,
                        builder: (context, _) {
                          return CustomPaint(
                            painter: _KayakPreviewPainter(
                              progress: _animController.value,
                              hullColor: _hullColor,
                              bladeColor: _bladeColor,
                              glowColor: _glowColor,
                              pattern: _pattern,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Sélection du motif
            Text(
              isFr ? '🎨 Motif de la coque' : '🎨 Hull Pattern',
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.55,
              children: KayakPattern.values.map((pat) {
                final isSelected = _pattern == pat;
                return InkWell(
                  onTap: () => setState(() => _pattern = pat),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: isSelected ? AppColors.cyan.withOpacity(0.15) : AppColors.surfaceLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected ? AppColors.cyan : Colors.white12,
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _patternLabel(pat, isFr),
                          style: TextStyle(
                            color: isSelected ? AppColors.cyan : Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _patternDesc(pat, isFr),
                          style: const TextStyle(color: Colors.white54, fontSize: 10),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 16),
            _buildColorSection(
              title: isFr ? '🛶 Couleur de la coque' : '🛶 Hull Color',
              selected: _hullColor,
              onChanged: (c) => setState(() => _hullColor = c),
              isFr: isFr,
            ),
            const SizedBox(height: 14),
            _buildColorSection(
              title: isFr ? '⚡ Couleur des pales' : '⚡ Blade Color',
              selected: _bladeColor,
              onChanged: (c) => setState(() => _bladeColor = c),
              isFr: isFr,
            ),
            const SizedBox(height: 14),
            _buildColorSection(
              title: isFr ? '🌟 Couleur de l\'aura' : '🌟 Glow Color',
              selected: _glowColor,
              onChanged: (c) => setState(() => _glowColor = c),
              isFr: isFr,
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 14),
              Text(
                _errorMessage!,
                style: const TextStyle(color: AppColors.red, fontSize: 13),
              ),
            ],

            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _save,
                child: _isSaving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.background),
                      )
                    : Text(isFr ? 'Enregistrer mon kayak' : 'Save my kayak'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 42,
              child: TextButton(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                child: Text(
                  widget.isPostRegisterOnboarding
                      ? (isFr ? 'Passer cette étape' : 'Skip for now')
                      : (isFr ? 'Annuler' : 'Cancel'),
                  style: const TextStyle(color: Colors.white60),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildColorSection({
    required String title,
    required Color selected,
    required ValueChanged<Color> onChanged,
    required bool isFr,
  }) {
    final hex = KayakCustomization.colorToHex(selected).toUpperCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
            ),
            InkWell(
              onTap: () => _pickCustomColor(
                initialColor: selected,
                onSelected: onChanged,
                title: title,
              ),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceLight,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: selected,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white54),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      hex,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.colorize, size: 14, color: AppColors.cyan),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final color in _presetColors)
              GestureDetector(
                onTap: () => onChanged(color),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: (selected.value & 0x00FFFFFF) == (color.value & 0x00FFFFFF)
                          ? AppColors.cyan
                          : Colors.white24,
                      width: (selected.value & 0x00FFFFFF) == (color.value & 0x00FFFFFF) ? 2.5 : 1,
                    ),
                    boxShadow: (selected.value & 0x00FFFFFF) == (color.value & 0x00FFFFFF)
                        ? [BoxShadow(color: color.withOpacity(0.5), blurRadius: 6)]
                        : null,
                  ),
                  child: (selected.value & 0x00FFFFFF) == (color.value & 0x00FFFFFF)
                      ? Icon(
                          Icons.check,
                          size: 16,
                          color: color.computeLuminance() > 0.6 ? Colors.black : Colors.white,
                        )
                      : null,
                ),
              ),
            GestureDetector(
              onTap: () => _pickCustomColor(
                initialColor: selected,
                onSelected: onChanged,
                title: title,
              ),
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const SweepGradient(
                    colors: [
                      Colors.red,
                      Colors.yellow,
                      Colors.green,
                      Colors.cyan,
                      Colors.blue,
                      Colors.purple,
                      Colors.red,
                    ],
                  ),
                  border: Border.all(color: Colors.white38),
                ),
                child: const Icon(Icons.palette, size: 15, color: Colors.white),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _KayakPreviewPainter extends CustomPainter {
  final double progress;
  final Color hullColor;
  final Color bladeColor;
  final Color glowColor;
  final KayakPattern pattern;

  _KayakPreviewPainter({
    required this.progress,
    required this.hullColor,
    required this.bladeColor,
    required this.glowColor,
    required this.pattern,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.52;
    final cy = h * 0.5;

    // Fond eau + lignes défilantes
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF061020), Color(0xFF0B1C36), Color(0xFF061020)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), bgPaint);

    // Lignes d'eau animées
    final linePaint = Paint()
      ..color = Colors.white.withOpacity(0.08)
      ..strokeWidth = 1.2;
    for (int i = 0; i < 6; i++) {
      final y = (h / 7) * (i + 1);
      final shift = ((progress * 5 + i * 0.23) % 1.0) * w;
      canvas.drawLine(Offset(w - shift, y), Offset(w - shift - 36, y), linePaint);
      canvas.drawLine(Offset(w - shift + w, y), Offset(w - shift + w - 36, y), linePaint);
    }

    const scale = 2.6;
    const hullRx = 16.0 * scale;
    const hullRy = 4.5 * scale;

    // Sillage
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx - hullRx - 16, cy), width: 28 * scale, height: 9 * scale),
      Paint()..color = glowColor.withOpacity(0.28),
    );

    // Halo lumineux
    final haloRect = Rect.fromCenter(center: Offset(cx, cy), width: hullRx * 2 + 16, height: hullRy * 2 + 12);
    canvas.drawOval(
      haloRect,
      Paint()
        ..color = glowColor.withOpacity(0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7,
    );
    canvas.drawOval(
      haloRect,
      Paint()
        ..color = glowColor.withOpacity(0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Rames animées
    final strokeAngle = math.sin(progress * math.pi * 2 * 5) * 0.55;
    const oarLen = 9.5 * scale;
    final dxOar = math.sin(strokeAngle) * oarLen;
    final dyOar = math.cos(strokeAngle) * oarLen;
    canvas.drawLine(
      Offset(cx - dxOar, cy - dyOar),
      Offset(cx + dxOar, cy + dyOar),
      Paint()
        ..color = bladeColor
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    // Coque selon motif
    final hullRect = Rect.fromCenter(center: Offset(cx, cy), width: hullRx * 2, height: hullRy * 2);
    if (pattern == KayakPattern.gradient) {
      canvas.drawOval(
        hullRect,
        Paint()
          ..shader = LinearGradient(
            colors: [hullColor, glowColor],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ).createShader(hullRect),
      );
    } else if (pattern == KayakPattern.dualTone) {
      canvas.drawOval(hullRect, Paint()..color = hullColor);
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(cx - hullRx, cy, hullRx * 2, hullRy));
      canvas.drawOval(hullRect, Paint()..color = bladeColor.withOpacity(0.85));
      canvas.restore();
    } else {
      canvas.drawOval(hullRect, Paint()..color = hullColor);
      if (pattern == KayakPattern.racingStripe) {
        canvas.drawLine(
          Offset(cx - hullRx * 0.75, cy),
          Offset(cx + hullRx * 0.75, cy),
          Paint()
            ..color = Colors.white.withOpacity(0.88)
            ..strokeWidth = 2.6,
        );
      }
    }

    // Contour
    canvas.drawOval(
      hullRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Cockpit & rameur
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx - 2, cy), width: 10 * scale, height: 4 * scale),
      Paint()..color = const Color(0xFF060913),
    );
    canvas.drawCircle(
      Offset(cx - 4, cy),
      2.5 * scale,
      Paint()..color = AppColors.yellow,
    );
  }

  @override
  bool shouldRepaint(covariant _KayakPreviewPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.hullColor != hullColor ||
        oldDelegate.bladeColor != bladeColor ||
        oldDelegate.glowColor != glowColor ||
        oldDelegate.pattern != pattern;
  }
}

class _HsvColorPickerDialog extends StatefulWidget {
  final String title;
  final Color initialColor;

  const _HsvColorPickerDialog({
    required this.title,
    required this.initialColor,
  });

  @override
  State<_HsvColorPickerDialog> createState() => _HsvColorPickerDialogState();
}

class _HsvColorPickerDialogState extends State<_HsvColorPickerDialog> {
  late HSVColor _hsv;
  late TextEditingController _hexController;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
    _hexController = TextEditingController(
      text: KayakCustomization.colorToHex(widget.initialColor).toUpperCase(),
    );
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _updateHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      _hexController.text = KayakCustomization.colorToHex(next.toColor()).toUpperCase();
    });
  }

  void _onHexChanged(String val) {
    final clean = val.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) {
        setState(() {
          _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentColor = _hsv.toColor();
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(widget.title, style: const TextStyle(color: Colors.white, fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 44,
              width: double.infinity,
              decoration: BoxDecoration(
                color: currentColor,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white30),
              ),
            ),
            const SizedBox(height: 14),
            _sliderRow('Teinte', _hsv.hue, 0, 360, (v) => _updateHsv(_hsv.withHue(v))),
            _sliderRow('Saturation', _hsv.saturation, 0, 1, (v) => _updateHsv(_hsv.withSaturation(v))),
            _sliderRow('Luminosité', _hsv.value, 0, 1, (v) => _updateHsv(_hsv.withValue(v))),
            const SizedBox(height: 10),
            TextField(
              controller: _hexController,
              onChanged: _onHexChanged,
              style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
              decoration: InputDecoration(
                labelText: 'Code Hex (#RRGGBB)',
                filled: true,
                fillColor: AppColors.surfaceLight,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler', style: TextStyle(color: Colors.white60)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(currentColor),
          child: const Text('Valider'),
        ),
      ],
    );
  }

  Widget _sliderRow(String label, double value, double min, double max, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          activeColor: AppColors.cyan,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
