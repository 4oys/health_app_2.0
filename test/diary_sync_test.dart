import 'package:flutter_test/flutter_test.dart';
import 'package:health_app_ui/features/health/data/backup_api.dart';
import 'package:health_app_ui/features/health/data/diary_sync.dart';

const _day = '2026-12-14';

Map<String, Object?> _snapshot({
  List<Map<String, Object?>> food = const [],
  List<Map<String, Object?>> water = const [],
}) => {
  'version': 1,
  'tables': {
    'profile': [
      {'id': 1, 'name': 'QA'},
    ],
    'food_entries': food,
    'water': water,
    'water_additions': [],
    'water_settings': [],
    'weight_history': [],
    'weekly_meal_templates': [],
  },
};

Map<String, Object?> _food(int id, {int grams = 100, int order = 1}) => {
  'entry_id': id,
  'sequence': order,
  'day': _day,
  'grams': grams,
};

void main() {
  test(
    'merges different entries from two phones with colliding SQLite order',
    () {
      final initial = _snapshot();
      final a = _snapshot(food: [_food(1)]);
      final b = _snapshot(food: [_food(2)]);
      final merged = mergeDiarySnapshots(initial, a, b);
      final tables = merged['tables'] as Map;
      expect(tables['food_entries'], [_food(1), _food(2, order: 2)]);
    },
  );

  test('retains a deletion and an independent edit', () {
    final initial = _snapshot(food: [_food(1), _food(2, order: 2)]);
    final a = _snapshot(food: [_food(2, order: 2)]);
    final b = _snapshot(food: [_food(1), _food(2, grams: 150, order: 2)]);
    final merged = mergeDiarySnapshots(initial, a, b);
    expect((merged['tables'] as Map)['food_entries'], [_food(2, grams: 150)]);
  });

  test('same-record conflicts preserve both snapshots for resolution', () {
    final initial = _snapshot(food: [_food(1)]);
    final a = _snapshot(food: [_food(1, grams: 150)]);
    final b = _snapshot(food: [_food(1, grams: 175)]);
    expect(
      () => mergeDiarySnapshots(initial, a, b),
      throwsA(isA<BackupException>()),
    );
  });

  test('different days of water are merged', () {
    final initial = _snapshot();
    final a = _snapshot(
      water: [
        {'day': _day, 'volume': 250},
      ],
    );
    final b = _snapshot(
      water: [
        {'day': '2026-12-15', 'volume': 500},
      ],
    );
    final merged = mergeDiarySnapshots(initial, a, b);
    expect((merged['tables'] as Map)['water'], [
      {'day': _day, 'volume': 250},
      {'day': '2026-12-15', 'volume': 500},
    ]);
  });
}
