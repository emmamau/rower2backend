import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/i18n_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/favorite_private_challenge.dart';
import '../models/private_room_models.dart';

/// Modale invitant l'utilisateur à choisir une nouvelle date lors de la relance
/// d'un défi favori programmé (duel 1v1 ou salon multijoueur avec date),
/// tout en conservant l'heure enregistrée dans le favori pré-remplie.
class FavoriteDatePickerDialog extends StatefulWidget {
  final FavoritePrivateChallenge favorite;
  final I18nNotifier i18n;

  const FavoriteDatePickerDialog({
    super.key,
    required this.favorite,
    required this.i18n,
  });

  static Future<DateTime?> show(
    BuildContext context, {
    required FavoritePrivateChallenge favorite,
    required I18nNotifier i18n,
  }) {
    return showDialog<DateTime>(
      context: context,
      barrierDismissible: true,
      builder: (_) => FavoriteDatePickerDialog(
        favorite: favorite,
        i18n: i18n,
      ),
    );
  }

  @override
  State<FavoriteDatePickerDialog> createState() =>
      _FavoriteDatePickerDialogState();
}

class _FavoriteDatePickerDialogState extends State<FavoriteDatePickerDialog> {
  late DateTime _selectedDate;
  late int _selectedHour;
  late int _selectedMinute;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final initial = widget.favorite.defaultNextDateTime();
    _selectedDate = DateTime(initial.year, initial.month, initial.day);
    _selectedHour = widget.favorite.effectiveHour;
    _selectedMinute = widget.favorite.effectiveMinute;
  }

  DateTime get _combinedDateTime => widget.favorite.combineDateWithSavedTime(
        _selectedDate,
        overrideHour: _selectedHour,
        overrideMinute: _selectedMinute,
      );

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isBefore(today) ? today : _selectedDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 90)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = DateTime(picked.year, picked.month, picked.day);
      _validationError = null;
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _selectedHour, minute: _selectedMinute),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedHour = picked.hour;
      _selectedMinute = picked.minute;
      _validationError = null;
    });
  }

  void _confirm() {
    final target = _combinedDateTime;
    if (!target.isAfter(DateTime.now())) {
      setState(() {
        _validationError = widget.i18n.t('room_favorite_date_past_error');
      });
      return;
    }
    Navigator.of(context).pop(target);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    final fav = widget.favorite;
    final isDuel = fav.gameMode == PrivateGameMode.duel1v1;
    final dist = fav.prefs.targetDistance ?? 2000;
    final title = (fav.prefs.roomTitle ?? '').trim();
    final opponent = (fav.prefs.duelTargetLogin ?? '').trim();
    final dateStr = DateFormat('dd/MM/yyyy').format(_selectedDate);
    final timeStr =
        '${_selectedHour.toString().padLeft(2, '0')}:${_selectedMinute.toString().padLeft(2, '0')}';

    final summaryParts = <String>[
      if (title.isNotEmpty) title,
      if (isDuel && opponent.isNotEmpty) 'vs $opponent',
      '${dist}m',
    ];

    return AlertDialog(
      backgroundColor: const Color(0xFF0E172A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: AppColors.yellow.withOpacity(0.55), width: 1.2),
      ),
      title: Row(
        children: [
          const Icon(Icons.star_rounded, color: AppColors.yellow, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              i18n.t('room_favorite_pick_date_title'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (summaryParts.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.yellow.withOpacity(0.10),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.yellow.withOpacity(0.35)),
              ),
              child: Text(
                summaryParts.join(' · '),
                style: const TextStyle(
                  color: AppColors.yellow,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            i18n.t('room_favorite_pick_date_desc', {'time': fav.formattedSavedTime}),
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: InkWell(
                  key: const Key('favorite_date_picker_date_btn'),
                  onTap: _pickDate,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFF162238),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.cyan.withOpacity(0.55)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_today_rounded,
                            color: AppColors.cyan, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            dateStr,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: InkWell(
                  key: const Key('favorite_date_picker_time_btn'),
                  onTap: _pickTime,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFF162238),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.yellow.withOpacity(0.55)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.schedule_rounded,
                            color: AppColors.yellow, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          timeStr,
                          style: const TextStyle(
                            color: AppColors.yellow,
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_validationError != null) ...[
            const SizedBox(height: 10),
            Text(
              _validationError!,
              style: const TextStyle(
                color: Colors.redAccent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(
            i18n.t('btn_cancel'),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
        ElevatedButton.icon(
          key: const Key('favorite_date_picker_confirm_btn'),
          onPressed: _confirm,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.yellow,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.star_rounded, size: 18),
          label: Text(
            i18n.t('room_favorite_launch_confirm'),
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
      ],
    );
  }
}
