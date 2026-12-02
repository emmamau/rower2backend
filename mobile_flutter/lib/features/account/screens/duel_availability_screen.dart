import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../auth/models/duel_preferences.dart';

class DuelAvailabilityScreen extends ConsumerStatefulWidget {
  const DuelAvailabilityScreen({super.key});

  @override
  ConsumerState<DuelAvailabilityScreen> createState() => _DuelAvailabilityScreenState();
}

class _DuelAvailabilityScreenState extends ConsumerState<DuelAvailabilityScreen> {
  late DuelPreferences _prefs;
  bool _loading = true;
  bool _saving = false;

  static const List<String> _commonTimezones = [
    'Europe/Paris',
    'Europe/London',
    'Europe/Brussels',
    'Europe/Zurich',
    'America/Montreal',
    'America/New_York',
    'UTC',
  ];

  @override
  void initState() {
    super.initState();
    _prefs = ref.read(authControllerProvider).valueOrNull?.duelPreferences ??
        const DuelPreferences();
    _fetchPreferences();
  }

  Future<void> _fetchPreferences() async {
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final res = await ref.read(apiClientProvider).getDuelPreferences(user.id);
      if (res.statusCode == 200 && res.data is Map && res.data['duelPreferences'] is Map) {
        final loaded = DuelPreferences.fromMap(
          Map<String, dynamic>.from(res.data['duelPreferences'] as Map),
        );
        if (mounted) {
          setState(() {
            _prefs = loaded;
            _loading = false;
          });
        }
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final isFr = ref.read(i18nProvider) == 'fr';
    setState(() => _saving = true);
    try {
      await ref.read(authControllerProvider.notifier).updateDuelPreferences(_prefs);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text(
              isFr ? 'Disponibilités duel enregistrées !' : 'Duel availability saved!',
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(e.toString().replaceFirst('Exception: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initialStr = isStart ? _prefs.absenceStartDate : _prefs.absenceEndDate;
    final initial = DateTime.tryParse(initialStr ?? '') ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked == null) return;
    final ymd =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    setState(() {
      if (isStart) {
        _prefs = _prefs.copyWith(absenceStartDate: ymd);
      } else {
        _prefs = _prefs.copyWith(absenceEndDate: ymd);
      }
    });
  }

  Future<void> _addTimeWindow() async {
    final isFr = ref.read(i18nProvider) == 'fr';
    final start = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 18, minute: 0),
      helpText: isFr ? 'Heure de début' : 'Start time',
    );
    if (start == null || !mounted) return;

    final end = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (start.hour + 2).clamp(0, 23), minute: start.minute),
      helpText: isFr ? 'Heure de fin' : 'End time',
    );
    if (end == null || !mounted) return;

    final startMinutes = start.hour * 60 + start.minute;
    final endMinutes = end.hour * 60 + end.minute;
    if (endMinutes <= startMinutes) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orangeAccent,
          content: Text(
            isFr
                ? 'L\'heure de fin doit être après l\'heure de début.'
                : 'End time must be after start time.',
          ),
        ),
      );
      return;
    }

    final fmt = (TimeOfDay t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() {
      _prefs = _prefs.copyWith(
        availableWindows: [
          ..._prefs.availableWindows,
          DuelTimeWindow(startTime: fmt(start), endTime: fmt(end)),
        ],
      );
    });
  }

  void _toggleRefusedDay(int day) {
    final next = List<int>.from(_prefs.refusedDays);
    if (next.contains(day)) {
      next.remove(day);
    } else {
      next.add(day);
      next.sort();
    }
    setState(() {
      _prefs = _prefs.copyWith(refusedDays: next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isFr = ref.watch(i18nProvider) == 'fr';
    final dayLabels = isFr
        ? const {1: 'Lun', 2: 'Mar', 3: 'Mer', 4: 'Jeu', 5: 'Ven', 6: 'Sam', 0: 'Dim'}
        : const {1: 'Mon', 2: 'Tue', 3: 'Wed', 4: 'Thu', 5: 'Fri', 6: 'Sat', 0: 'Sun'};

    final tzOptions = _commonTimezones.contains(_prefs.timezone)
        ? _commonTimezones
        : [_prefs.timezone, ..._commonTimezones];

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          isFr ? 'Disponibilité Duels' : 'Duel Availability',
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.cyan))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _CardSection(
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppColors.cyan,
                    title: Text(
                      isFr ? 'Accepter les défis 1v1' : 'Accept 1v1 challenges',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      isFr
                          ? 'Permet aux autres rameurs de te proposer un duel.'
                          : 'Allows other rowers to challenge you to a duel.',
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    value: _prefs.acceptsDuels,
                    onChanged: (val) => setState(() => _prefs = _prefs.copyWith(acceptsDuels: val)),
                  ),
                ),
                const SizedBox(height: 12),

                _CardSection(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeColor: Colors.orangeAccent,
                        title: Text(
                          isFr ? 'Mode absent' : 'Away mode',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          isFr
                              ? 'Suspend temporairement ta disponibilité aux duels.'
                              : 'Temporarily pauses your duel availability.',
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                        value: _prefs.isAbsent,
                        onChanged: (val) => setState(() => _prefs = _prefs.copyWith(isAbsent: val)),
                      ),
                      const Divider(color: Colors.white10),
                      const SizedBox(height: 8),
                      Text(
                        isFr ? 'Période d\'absence planifiée (optionnel)' : 'Scheduled absence (optional)',
                        style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _DatePickButton(
                              label: isFr ? 'Début' : 'Start',
                              value: _prefs.absenceStartDate,
                              onTap: () => _pickDate(isStart: true),
                              onClear: _prefs.absenceStartDate != null
                                  ? () => setState(() => _prefs = _prefs.copyWith(clearAbsenceStart: true))
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _DatePickButton(
                              label: isFr ? 'Fin' : 'End',
                              value: _prefs.absenceEndDate,
                              onTap: () => _pickDate(isStart: false),
                              onClear: _prefs.absenceEndDate != null
                                  ? () => setState(() => _prefs = _prefs.copyWith(clearAbsenceEnd: true))
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                _CardSection(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isFr ? 'Jours refusés' : 'Unavailable days',
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isFr
                            ? 'Sélectionne les jours où tu ne souhaites pas recevoir de duel.'
                            : 'Select days when you are not available for duels.',
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in dayLabels.entries)
                            FilterChip(
                              selected: _prefs.refusedDays.contains(entry.key),
                              label: Text(entry.value),
                              labelStyle: TextStyle(
                                color: _prefs.refusedDays.contains(entry.key)
                                    ? Colors.white
                                    : Colors.white70,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                              selectedColor: Colors.redAccent.withOpacity(0.75),
                              backgroundColor: const Color(0xFF1E2638),
                              checkmarkColor: Colors.white,
                              onSelected: (_) => _toggleRefusedDay(entry.key),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                _CardSection(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            isFr ? 'Plages horaires disponibles' : 'Available time windows',
                            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                          TextButton.icon(
                            onPressed: _addTimeWindow,
                            icon: const Icon(Icons.add, size: 18, color: AppColors.cyan),
                            label: Text(
                              isFr ? 'Ajouter' : 'Add',
                              style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      if (_prefs.availableWindows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            isFr
                                ? 'Aucune plage horaire configurée.'
                                : 'No time windows configured.',
                            style: const TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        )
                      else
                        for (int i = 0; i < _prefs.availableWindows.length; i++)
                          Container(
                            margin: const EdgeInsets.only(top: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E2638),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white10),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.schedule, color: AppColors.cyan, size: 18),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '${_prefs.availableWindows[i].startTime}  →  ${_prefs.availableWindows[i].endTime}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                                  onPressed: () {
                                    final next = List<DuelTimeWindow>.from(_prefs.availableWindows)..removeAt(i);
                                    setState(() => _prefs = _prefs.copyWith(availableWindows: next));
                                  },
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                _CardSection(
                  child: Row(
                    children: [
                      const Icon(Icons.public, color: AppColors.cyan, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          isFr ? 'Fuseau horaire' : 'Timezone',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ),
                      DropdownButton<String>(
                        value: _prefs.timezone,
                        dropdownColor: AppColors.surface,
                        style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700),
                        underline: const SizedBox.shrink(),
                        items: tzOptions
                            .map((tz) => DropdownMenuItem(value: tz, child: Text(tz)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _prefs = _prefs.copyWith(timezone: val));
                          }
                        },
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.cyan,
                    foregroundColor: const Color(0xFF060D1D),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF060D1D)),
                        )
                      : Text(
                          isFr ? 'ENREGISTRER' : 'SAVE',
                          style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.8),
                        ),
                ),
              ],
            ),
    );
  }
}

class _CardSection extends StatelessWidget {
  final Widget child;
  const _CardSection({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: child,
    );
  }
}

class _DatePickButton extends StatelessWidget {
  final String label;
  final String? value;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  const _DatePickButton({
    required this.label,
    required this.value,
    required this.onTap,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF1E2638),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                  const SizedBox(height: 2),
                  Text(
                    value ?? '—',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ],
              ),
            ),
            if (onClear != null)
              GestureDetector(
                onTap: onClear,
                child: const Icon(Icons.close, color: Colors.white54, size: 16),
              )
            else
              const Icon(Icons.calendar_today, color: AppColors.cyan, size: 16),
          ],
        ),
      ),
    );
  }
}
