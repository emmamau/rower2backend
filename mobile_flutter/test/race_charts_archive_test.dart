import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/race/models/stroke_power_tracker.dart';
import 'package:rower_race_mobile/features/race/services/race_charts_archive.dart';

class _MemoryStorage extends SecureStorageService {
  final Map<String, String> values = {};

  @override
  Future<String?> readString(String key) async => values[key];

  @override
  Future<void> writeString(String key, String value) async {
    values[key] = value;
  }
}

SavedRaceCharts _race(String id, int at, {int strokes = 3}) => SavedRaceCharts(
      raceId: id,
      savedAtMs: at,
      targetDistance: 2000,
      samples: List.generate(
        strokes,
        (i) => StrokePowerSample(
          strokeNumber: i + 1,
          watts: 200 + i,
          elapsedSeconds: i,
          timestampMs: i,
        ),
      ),
    );

void main() {
  const free = UserProfile(id: 'u1', login: 'u1', name: 'U1');
  final subscriber = free.copyWith(isSubscriber: true);

  test('a free player gets the last race back after subscribing', () async {
    final archive = RaceChartsArchive(_MemoryStorage());
    await archive.save(free, _race('a', 1));
    await archive.save(free, _race('b', 2));

    expect(await archive.load(free), isEmpty);
    expect((await archive.load(subscriber)).map((r) => r.raceId), ['b']);
  });

  test('a subscriber keeps the ten most recent races', () async {
    final archive = RaceChartsArchive(_MemoryStorage());
    for (var i = 0; i < 12; i++) {
      await archive.save(subscriber, _race('r$i', i));
    }
    await archive.save(subscriber, _race('r11', 11));

    final saved = await archive.load(subscriber);
    expect(saved.length, 10);
    expect(saved.first.raceId, 'r11');
    expect(saved.last.raceId, 'r2');
  });

  test('charts are found by race id, whatever its case', () async {
    final archive = RaceChartsArchive(_MemoryStorage());
    await archive.save(subscriber, _race('ABC', 1));

    expect((await archive.loadByRaceId(subscriber)).keys, ['abc']);
  });

  test('a free player only finds the pending race', () async {
    final archive = RaceChartsArchive(_MemoryStorage());
    await archive.save(free, _race('a', 1));
    await archive.save(free, _race('b', 2));

    expect((await archive.loadByRaceId(free)).keys, ['b']);
  });

  test('long races are downsampled and keep both ends', () {
    final restored =
        SavedRaceCharts.fromJson(_race('long', 1, strokes: 1500).toJson());
    expect(restored.samples.length, SavedRaceCharts.maxStoredSamples);
    expect(restored.samples.first.strokeNumber, 1);
    expect(restored.samples.last.strokeNumber, 1500);
  });
}
