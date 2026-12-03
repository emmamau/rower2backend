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
    final i18n = ref.read(i18nProvider.notifier);
    setState(() => _saving = true);
    try {
      await ref.read(authControllerProvider.notifier).updateDuelPreferences(_prefs);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text(i18n.t('acct_duel_saved')),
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
    final i18n = ref.read(i18nProvider.notifier);
    final start = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 18, minute: 0),
      helpText: i18n.t('acct_duel_start_time'),
    );
    if (start == null || !mounted) return;

    final end = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (start.hour + 2).clamp(0, 23), minute: start.minute),
      helpText: i18n.t('acct_duel_end_time'),
    );
    if (end == null || !mounted) return;

    final startMinutes = start.hour * 60 + start.minute;
    final endMinutes = end.hour * 60 + end.minute;
    if (endMinutes <= startMinutes) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orangeAccent,
          content: Text(i18n.t('acct_duel_end_after_start')),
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
    ref.watch(i18nProvider);
    final i18n = ref.read(i18nProvider.notifier);
    final dayLabels = {
      1: i18n.t('acct_duel_day_mon'),
      2: i18n.t('acct_duel_day_tue'),
      3: i18n.t('acct_duel_day_wed'),
      4: i18n.t('acct_duel_day_thu'),
      5: i18n.t('acct_duel_day_fri'),
      6: i18n.t('acct_duel_day_sat'),
      0: i18n.t('acct_duel_day_sun'),
    };

    final tzOptions = _commonTimezones.contains(_prefs.timezone)
        ? _commonTimezones
        : [_prefs.timezone, ..._commonTimezones];

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        title: Text(
          i18n.t('acct_duel_title'),
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.cyan))
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                32 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                _CardSection(
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppColors.cyan,
                    title: Text(
                      i18n.t('acct_duel_accept_title'),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      i18n.t('acct_duel_accept_sub'),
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
                          i18n.t('acct_duel_away_title'),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          i18n.t('acct_duel_away_sub'),
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                        value: _prefs.isAbsent,
                        onChanged: (val) => setState(() => _prefs = _prefs.copyWith(isAbsent: val)),
                      ),
                      const Divider(color: Colors.white10),
                      const SizedBox(height: 8),
                      Text(
                        i18n.t('acct_duel_absence_title'),
                        style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _DatePickButton(
                              label: i18n.t('acct_duel_start_date'),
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
                              label: i18n.t('acct_duel_end_date'),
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
                        i18n.t('acct_duel_unavailable_days'),
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        i18n.t('acct_duel_unavailable_days_sub'),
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
                            i18n.t('acct_duel_time_windows'),
                            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                          TextButton.icon(
                            onPressed: _addTimeWindow,
                            icon: const Icon(Icons.add, size: 18, color: AppColors.cyan),
                            label: Text(
                              i18n.t('acct_duel_add'),
                              style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      if (_prefs.availableWindows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            i18n.t('acct_duel_no_windows'),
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
                          i18n.t('acct_duel_timezone'),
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
                    minimumSize: const Size.fromHeight(52),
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
                          i18n.t('acct_duel_save'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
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
