class DuelTimeWindow {
  final String startTime;
  final String endTime;

  const DuelTimeWindow({
    required this.startTime,
    required this.endTime,
  });

  factory DuelTimeWindow.fromMap(Map<String, dynamic> map) {
    return DuelTimeWindow(
      startTime: map['startTime']?.toString() ?? '18:00',
      endTime: map['endTime']?.toString() ?? '21:00',
    );
  }

  Map<String, dynamic> toMap() => {
        'startTime': startTime,
        'endTime': endTime,
      };
}

class DuelPreferences {
  final bool acceptsDuels;
  final bool isAbsent;
  final String? absenceStartDate;
  final String? absenceEndDate;
  final List<int> refusedDays;
  final List<DuelTimeWindow> availableWindows;
  final String timezone;

  const DuelPreferences({
    this.acceptsDuels = true,
    this.isAbsent = false,
    this.absenceStartDate,
    this.absenceEndDate,
    this.refusedDays = const [],
    this.availableWindows = const [
      DuelTimeWindow(startTime: '18:00', endTime: '21:00'),
    ],
    this.timezone = 'Europe/Paris',
  });

  DuelPreferences copyWith({
    bool? acceptsDuels,
    bool? isAbsent,
    String? absenceStartDate,
    bool clearAbsenceStart = false,
    String? absenceEndDate,
    bool clearAbsenceEnd = false,
    List<int>? refusedDays,
    List<DuelTimeWindow>? availableWindows,
    String? timezone,
  }) {
    return DuelPreferences(
      acceptsDuels: acceptsDuels ?? this.acceptsDuels,
      isAbsent: isAbsent ?? this.isAbsent,
      absenceStartDate: clearAbsenceStart ? null : (absenceStartDate ?? this.absenceStartDate),
      absenceEndDate: clearAbsenceEnd ? null : (absenceEndDate ?? this.absenceEndDate),
      refusedDays: refusedDays ?? this.refusedDays,
      availableWindows: availableWindows ?? this.availableWindows,
      timezone: timezone ?? this.timezone,
    );
  }

  factory DuelPreferences.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const DuelPreferences();

    final refused = <int>[];
    if (map['refusedDays'] is List) {
      for (final d in map['refusedDays'] as List) {
        final n = d is num ? d.toInt() : int.tryParse(d?.toString() ?? '');
        if (n != null && n >= 0 && n <= 6 && !refused.contains(n)) {
          refused.add(n);
        }
      }
      refused.sort();
    }

    final windows = <DuelTimeWindow>[];
    if (map['availableWindows'] is List) {
      for (final w in map['availableWindows'] as List) {
        if (w is Map) {
          windows.add(DuelTimeWindow.fromMap(Map<String, dynamic>.from(w)));
        }
      }
    }

    final hasExplicitEmptyWindows =
        map['availableWindows'] is List && (map['availableWindows'] as List).isEmpty;

    return DuelPreferences(
      acceptsDuels: map['acceptsDuels'] is bool ? map['acceptsDuels'] as bool : true,
      isAbsent: map['isAbsent'] == true,
      absenceStartDate: map['absenceStartDate']?.toString().trim().isNotEmpty == true
          ? map['absenceStartDate'].toString().trim()
          : null,
      absenceEndDate: map['absenceEndDate']?.toString().trim().isNotEmpty == true
          ? map['absenceEndDate'].toString().trim()
          : null,
      refusedDays: refused,
      availableWindows: hasExplicitEmptyWindows
          ? const []
          : (windows.isNotEmpty
              ? windows
              : const [DuelTimeWindow(startTime: '18:00', endTime: '21:00')]),
      timezone: map['timezone']?.toString().trim().isNotEmpty == true
          ? map['timezone'].toString().trim()
          : 'Europe/Paris',
    );
  }

  Map<String, dynamic> toMap() => {
        'acceptsDuels': acceptsDuels,
        'isAbsent': isAbsent,
        'absenceStartDate': absenceStartDate,
        'absenceEndDate': absenceEndDate,
        'refusedDays': refusedDays,
        'availableWindows': availableWindows.map((w) => w.toMap()).toList(),
        'timezone': timezone,
      };
}
