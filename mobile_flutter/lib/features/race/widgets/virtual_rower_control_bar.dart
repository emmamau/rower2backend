import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../ble/services/ble_ftms_service.dart';

/// Panneau de contrôle tactile affiché pendant la course lorsque le Rameur Virtuel (Mode Test) est actif.
/// Permet au testeur de simuler des coups de rame manuels ou d'activer l'auto-rame à différentes allures.
class VirtualRowerControlBar extends ConsumerWidget {
  const VirtualRowerControlBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bleService = ref.watch(bleFtmsServiceProvider);
    if (!bleService.isVirtualRower) return const SizedBox.shrink();

    return StreamBuilder<AutoRowPace?>(
      stream: bleService.autoRowPaceStream,
      initialData: bleService.autoRowPace,
      builder: (context, snap) {
        final activePace = snap.data;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0B1726),
            border: const Border(
              top: BorderSide(color: Color(0xFF10B981), width: 1.5),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withOpacity(0.2),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF34D399).withOpacity(0.5)),
                      ),
                      child: const Text(
                        'MODE TEST',
                        style: TextStyle(
                          color: Color(0xFF34D399),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Auto-rame :',
                      style: TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _PaceChip(
                              label: 'Off',
                              selected: activePace == null,
                              onTap: () => bleService.setVirtualAutoRowPace(null),
                            ),
                            const SizedBox(width: 6),
                            for (final pace in AutoRowPace.values) ...[
                              _PaceChip(
                                label: '${pace.label} (${pace.spm})',
                                selected: activePace == pace,
                                onTap: () => bleService.setVirtualAutoRowPace(
                                  activePace == pace ? null : pace,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 2,
                    ),
                    icon: const Icon(Icons.rowing, size: 22),
                    label: const Text(
                      'COUP DE RAME (TAPER POUR AVANCER)',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 0.5),
                    ),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      bleService.triggerVirtualStroke();
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PaceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PaceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF10B981).withOpacity(0.28) : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? const Color(0xFF34D399) : Colors.white24,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF34D399) : Colors.white70,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
