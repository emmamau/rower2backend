import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../models/coach_models.dart';
import '../models/private_room_models.dart';

class CoachPlanEditorDialog extends ConsumerStatefulWidget {
  final CoachPlan? initialPlan;
  final bool isFr;

  const CoachPlanEditorDialog({
    super.key,
    this.initialPlan,
    this.isFr = true,
  });

  @override
  ConsumerState<CoachPlanEditorDialog> createState() => _CoachPlanEditorDialogState();
}

class _CoachPlanEditorDialogState extends ConsumerState<CoachPlanEditorDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _warmupCtrl;
  late final TextEditingController _cooldownCtrl;
  late List<CoachBlock> _blocks;
  late List<String> _paceTexts;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.initialPlan;
    _titleCtrl = TextEditingController(text: p?.title ?? '');
    _warmupCtrl = TextEditingController(text: '${p?.warmupDurationSec ?? 300}');
    _cooldownCtrl = TextEditingController(text: '${p?.cooldownDurationSec ?? 180}');
    _blocks = p != null && p.blocks.isNotEmpty
        ? p.blocks
            .map((b) => CoachBlock(
                  id: b.id,
                  effortType: b.effortType,
                  effortValue: b.effortValue,
                  restDurationSec: b.restDurationSec,
                  repetitions: b.repetitions,
                  targetPowerW: b.targetPowerW,
                  targetSpm: b.targetSpm,
                  targetHrBpm: b.targetHrBpm,
                  targetPaceSec: b.targetPaceSec,
                ))
            .toList()
        : [CoachBlock(targetHrBpm: 160)];
    _paceTexts = _blocks
        .map((b) => b.targetPaceSec != null && b.targetPaceSec! > 0 ? formatPaceSeconds(b.targetPaceSec!) : '')
        .toList();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _warmupCtrl.dispose();
    _cooldownCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final isFr = widget.isFr;
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _error = isFr ? 'Le titre du plan est obligatoire.' : 'Plan title is required.');
      return;
    }

    for (var i = 0; i < _blocks.length; i++) {
      final txt = _paceTexts[i].trim();
      if (txt.isEmpty) {
        _blocks[i].targetPaceSec = null;
      } else {
        final parsed = parsePaceText(txt);
        if (parsed == null || parsed < 75 || parsed > 300) {
          setState(() => _error = isFr
              ? 'Allure invalide sur le bloc ${i + 1} (format m:ss entre 1:15 et 5:00, ex. 1:55).'
              : 'Invalid pace on block ${i + 1} (use m:ss between 1:15 and 5:00, e.g. 1:55).');
          return;
        }
        _blocks[i].targetPaceSec = parsed;
      }
    }

    final warmup = int.tryParse(_warmupCtrl.text.trim()) ?? 0;
    final cooldown = int.tryParse(_cooldownCtrl.text.trim()) ?? 0;

    final plan = CoachPlan(
      id: widget.initialPlan?.id,
      title: title,
      warmupDurationSec: warmup.clamp(0, 3600),
      blocks: _blocks,
      cooldownDurationSec: cooldown.clamp(0, 3600),
    );

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final api = ref.read(apiClientProvider);
      final res = plan.id != null
          ? await api.updateCoachPlan(plan.id!, plan.toJson())
          : await api.createCoachPlan(plan.toJson());
      if (!mounted) return;
      final savedJson = res.data is Map && res.data['plan'] is Map
          ? Map<String, dynamic>.from(res.data['plan'])
          : null;
      Navigator.of(context).pop(savedJson != null ? CoachPlan.fromJson(savedJson) : plan);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = isFr ? 'Erreur lors de la sauvegarde.' : 'Failed to save plan.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFr = widget.isFr;
    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.initialPlan?.id != null
                          ? (isFr ? 'Modifier le plan Coach' : 'Edit Coach Plan')
                          : (isFr ? 'Nouveau plan Coach' : 'New Coach Plan'),
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _titleCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: isFr ? 'Titre du plan' : 'Plan title',
                        hintText: isFr ? 'Ex: Fractionné 30/30' : 'e.g. 30/30 Intervals',
                        labelStyle: const TextStyle(color: Colors.white60),
                        filled: true,
                        fillColor: AppColors.background,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _warmupCtrl,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(color: Colors.white),
                            decoration: InputDecoration(
                              labelText: isFr ? 'Échauffement (sec)' : 'Warmup (sec)',
                              labelStyle: const TextStyle(color: Colors.white60, fontSize: 12),
                              filled: true,
                              fillColor: AppColors.background,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _cooldownCtrl,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(color: Colors.white),
                            decoration: InputDecoration(
                              labelText: isFr ? 'Récupération (sec)' : 'Cooldown (sec)',
                              labelStyle: const TextStyle(color: Colors.white60, fontSize: 12),
                              filled: true,
                              fillColor: AppColors.background,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isFr ? 'Blocs d\'entraînement' : 'Training blocks',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                        TextButton.icon(
                          onPressed: _blocks.length >= 12
                              ? null
                              : () => setState(() {
                                    _blocks.add(
                                      CoachBlock(id: 'blk_${_blocks.length + 1}', effortValue: 60, repetitions: 4),
                                    );
                                    _paceTexts.add('');
                                  }),
                          icon: const Icon(Icons.add, size: 16, color: AppColors.cyan),
                          label: Text(isFr ? 'Ajouter' : 'Add', style: const TextStyle(color: AppColors.cyan)),
                        ),
                      ],
                    ),
                    ...List.generate(_blocks.length, (i) => _buildBlockCard(i, isFr)),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(isFr ? 'Annuler' : 'Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _saving ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.cyan,
                        foregroundColor: AppColors.background,
                      ),
                      child: Text(
                        _saving ? '...' : (isFr ? 'Enregistrer' : 'Save'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockCard(int idx, bool isFr) {
    final blk = _blocks[idx];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${isFr ? 'Bloc' : 'Block'} ${idx + 1}',
                style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700, fontSize: 12),
              ),
              if (_blocks.length > 1)
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => setState(() {
                    _blocks.removeAt(idx);
                    _paceTexts.removeAt(idx);
                  }),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: DropdownButtonFormField<String>(
                  value: blk.effortType,
                  dropdownColor: AppColors.surface,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: isFr ? 'Critère' : 'Type',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: [
                    DropdownMenuItem(value: 'duration', child: Text(isFr ? 'Durée (s)' : 'Duration (s)')),
                    DropdownMenuItem(value: 'strokes', child: Text(isFr ? 'Coups' : 'Strokes')),
                  ],
                  onChanged: (v) => setState(() => blk.effortType = v ?? 'duration'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: '${blk.effortValue}',
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: blk.effortType == 'strokes' ? (isFr ? 'Coups' : 'Strokes') : (isFr ? 'Sec' : 'Sec'),
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => blk.effortValue = int.tryParse(v) ?? blk.effortValue,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: '${blk.restDurationSec}',
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: isFr ? 'Repos (s)' : 'Rest (s)',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => blk.restDurationSec = int.tryParse(v) ?? 0,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: '${blk.repetitions}',
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: isFr ? 'Rép.' : 'Reps',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => blk.repetitions = (int.tryParse(v) ?? 1).clamp(1, 50),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: blk.targetPowerW?.toString() ?? '',
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: 'Watts',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => blk.targetPowerW = int.tryParse(v),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextFormField(
                  initialValue: blk.targetSpm?.toString() ?? '',
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: 'SPM',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => blk.targetSpm = int.tryParse(v),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextFormField(
                  initialValue: blk.targetHrBpm?.toString() ?? '',
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: 'BPM',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => blk.targetHrBpm = int.tryParse(v),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextFormField(
                  initialValue: _paceTexts[idx],
                  keyboardType: TextInputType.datetime,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: isFr ? 'Allure (m:ss)' : 'Pace (m:ss)',
                    hintText: '1:55',
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) {
                    _paceTexts[idx] = v;
                    final parsed = parsePaceText(v);
                    _blocks[idx].targetPaceSec = (parsed != null && parsed >= 75 && parsed <= 300) ? parsed : null;
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
