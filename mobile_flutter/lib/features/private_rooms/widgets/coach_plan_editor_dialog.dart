import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../models/coach_models.dart';
import '../models/private_room_models.dart';

class CoachPlanEditorDialog extends ConsumerStatefulWidget {
  final CoachPlan? initialPlan;

  const CoachPlanEditorDialog({
    super.key,
    this.initialPlan,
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
    final i18n = ref.read(i18nProvider.notifier);
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _error = i18n.t('room_coach_title_required'));
      return;
    }

    for (var i = 0; i < _blocks.length; i++) {
      final txt = _paceTexts[i].trim();
      if (txt.isEmpty) {
        _blocks[i].targetPaceSec = null;
      } else {
        final parsed = parsePaceText(txt);
        if (parsed == null || parsed < 75 || parsed > 300) {
          setState(() => _error = i18n.t('room_coach_invalid_pace', {'index': i + 1}));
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
        _error = i18n.t('room_coach_save_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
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
                          ? i18n.t('room_coach_edit_title')
                          : i18n.t('room_coach_new_title'),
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
                        labelText: i18n.t('room_coach_plan_title_label'),
                        hintText: i18n.t('room_coach_plan_title_hint'),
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
                              labelText: i18n.t('room_coach_warmup_sec'),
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
                              labelText: i18n.t('room_coach_cooldown_sec'),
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
                          i18n.t('room_coach_training_blocks'),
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
                          label: Text(i18n.t('room_coach_add'), style: const TextStyle(color: AppColors.cyan)),
                        ),
                      ],
                    ),
                    ...List.generate(_blocks.length, (i) => _buildBlockCard(i, i18n)),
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
                      child: Text(i18n.t('room_coach_cancel')),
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
                        _saving ? '...' : i18n.t('room_coach_save'),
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

  Widget _buildBlockCard(int idx, I18nNotifier i18n) {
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
                i18n.t('room_coach_block_num', {'index': idx + 1}),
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
                    labelText: i18n.t('room_coach_type'),
                    labelStyle: const TextStyle(color: Colors.white60, fontSize: 11),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: [
                    DropdownMenuItem(value: 'duration', child: Text(i18n.t('room_coach_duration_s'))),
                    DropdownMenuItem(value: 'strokes', child: Text(i18n.t('room_coach_strokes'))),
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
                    labelText: blk.effortType == 'strokes' ? i18n.t('room_coach_strokes') : i18n.t('room_coach_sec'),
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
                    labelText: i18n.t('room_coach_rest_s'),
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
                    labelText: i18n.t('room_coach_reps'),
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
                    labelText: i18n.t('room_coach_pace_label'),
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
