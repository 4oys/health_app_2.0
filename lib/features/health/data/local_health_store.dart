import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:sqflite/sqflite.dart';

import '../domain/models.dart';
import '../domain/calculations.dart';

typedef WaterIntake = ({int volumeMl, int? lastAddedMl});

class LocalHealthStore {
  LocalHealthStore(this.database);

  final Database database;

  static const defaultWaterGoalMl = 2000;
  static const defaultStepGoal = 10000;
  static const maxStepGoal = 100000;

  static const defaultDatabaseName = 'anvia_local.db';

  static String accountDatabaseName(String email) =>
      'anvia_account_${sha256.convert(utf8.encode(email))}.db';

  static Future<LocalHealthStore> open([
    String databaseName = defaultDatabaseName,
  ]) async {
    return LocalHealthStore(
      await openDatabase(
        '${await getDatabasesPath()}/$databaseName',
        version: 9,
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await db.execute(
              'ALTER TABLE food_entries ADD COLUMN food_water REAL',
            );
          }
          if (from < 3) {
            await _createTemplates(db);
            if (from == 2) await _migrateTemplates(db);
          }
          if (from < 4) await _createWaterSettings(db);
          if (from < 5) await _createWaterAdditions(db);
          if (from < 6) await _createWeightHistory(db);
          if (from < 7) await _createAppSettings(db);
          if (from < 8) {
            await db.execute(
              'ALTER TABLE profile ADD COLUMN manual_calories INTEGER',
            );
          }
          if (from < 9) {
            for (final column in [
              'manual_protein',
              'manual_fat',
              'manual_carbs',
            ]) {
              await db.execute(
                'ALTER TABLE profile ADD COLUMN $column INTEGER',
              );
            }
          }
        },
        onCreate: (db, _) async {
          await db.execute('''
          CREATE TABLE profile (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            name TEXT NOT NULL, email TEXT NOT NULL,
            age INTEGER NOT NULL, sex TEXT NOT NULL,
            height REAL NOT NULL, weight REAL NOT NULL, target REAL NOT NULL,
            goal TEXT NOT NULL, calories INTEGER NOT NULL, manual_calories INTEGER,
            manual_protein INTEGER, manual_fat INTEGER, manual_carbs INTEGER,
            activity TEXT NOT NULL, active INTEGER NOT NULL
          )
        ''');
          await db.execute('''
          CREATE TABLE food_entries (
            sequence INTEGER PRIMARY KEY AUTOINCREMENT,
            entry_id INTEGER NOT NULL, day TEXT NOT NULL,
            meal TEXT NOT NULL, grams REAL NOT NULL CHECK (grams > 0),
            product_id INTEGER NOT NULL, product_name TEXT NOT NULL,
            kcal REAL NOT NULL, protein REAL NOT NULL, fat REAL NOT NULL,
            carbs REAL NOT NULL, barcode TEXT NOT NULL, food_water REAL
          )
        ''');
          await db.execute(
            'CREATE INDEX food_day_meal ON food_entries(day, meal)',
          );
          await db.execute('''
          CREATE TABLE water (
            day TEXT PRIMARY KEY, volume INTEGER NOT NULL CHECK (volume >= 0)
          )
        ''');
          await _createTemplates(db);
          await _createWaterSettings(db);
          await _createWaterAdditions(db);
          await _createWeightHistory(db);
          await _createAppSettings(db);
        },
      ),
    );
  }

  static Future<void> _createAppSettings(Database db) => db.execute(
    'CREATE TABLE app_settings (name TEXT PRIMARY KEY, value TEXT NOT NULL)',
  );

  Future<String?> loadSelectedDiary() async {
    final rows = await database.query(
      'app_settings',
      where: 'name = ?',
      whereArgs: ['selected_diary'],
      limit: 1,
    );
    return rows.firstOrNull?['value'] as String?;
  }

  Future<void> selectDiary(String databaseName) async {
    await database.insert('app_settings', {
      'name': 'selected_diary',
      'value': databaseName,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> loadAccountEmail() async {
    final rows = await database.query(
      'app_settings',
      where: 'name = ?',
      whereArgs: ['account_email'],
      limit: 1,
    );
    return rows.firstOrNull?['value'] as String?;
  }

  Future<void> bindAccount(String email) => database.transaction((txn) async {
    final rows = await txn.query(
      'app_settings',
      where: 'name = ?',
      whereArgs: ['account_email'],
    );
    if (rows.isNotEmpty && rows.single['value'] != email) {
      throw StateError('A different account owns this local diary');
    }
    if (rows.isEmpty) {
      await txn.insert('app_settings', {
        'name': 'account_email',
        'value': email,
      });
    }
    await txn.update('profile', {'active': 1});
  });

  Future<String?> loadThemeMode() async {
    final rows = await database.query(
      'app_settings',
      where: 'name = ?',
      whereArgs: ['theme_mode'],
      limit: 1,
    );
    return rows.firstOrNull?['value'] as String?;
  }

  Future<void> saveThemeMode(String value) async {
    await database.insert('app_settings', {
      'name': 'theme_mode',
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> loadStepGoal() async {
    final rows = await database.query(
      'app_settings',
      columns: ['value'],
      where: 'name = ?',
      whereArgs: ['step_goal'],
      limit: 1,
    );
    final goal = int.tryParse(rows.firstOrNull?['value'] as String? ?? '');
    return goal != null && goal >= 1 && goal <= maxStepGoal
        ? goal
        : defaultStepGoal;
  }

  Future<void> saveStepGoal(int value) async {
    RangeError.checkValueInInterval(value, 1, maxStepGoal);
    await database.insert('app_settings', {
      'name': 'step_goal',
      'value': value.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _createWeightHistory(Database db) => db.execute(
    'CREATE TABLE weight_history (day TEXT PRIMARY KEY, '
    'kg REAL NOT NULL CHECK (kg > 0))',
  );

  Future<List<WeightRecord>> loadWeights() async => [
    for (final row in await database.query('weight_history', orderBy: 'day'))
      WeightRecord(
        DateTime.parse(row['day'] as String),
        (row['kg'] as num).toDouble(),
      ),
  ];

  Future<void> saveWeight(WeightRecord record) => _saveWeight(database, record);

  static Future<void> _saveWeight(
    DatabaseExecutor db,
    WeightRecord record,
  ) async {
    await db.insert('weight_history', {
      'day': dayKey(record.date),
      'kg': record.kg,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _createWaterAdditions(Database db) async {
    await db.execute(
      'CREATE TABLE water_additions (sequence INTEGER PRIMARY KEY AUTOINCREMENT, '
      'day TEXT NOT NULL, amount_ml INTEGER NOT NULL CHECK (amount_ml > 0))',
    );
    await db.execute(
      'CREATE INDEX water_additions_day ON water_additions(day, sequence)',
    );
  }

  static Future<void> _createWaterSettings(Database db) => db.execute(
    'CREATE TABLE water_settings (id INTEGER PRIMARY KEY CHECK (id = 1), '
    'goal_ml INTEGER NOT NULL CHECK (goal_ml BETWEEN 1 AND 100000))',
  );

  Future<int> loadWaterGoal() async {
    final rows = await database.query('water_settings', limit: 1);
    return rows.isEmpty ? defaultWaterGoalMl : rows.single['goal_ml'] as int;
  }

  Future<void> saveWaterGoal(int goalMl) async {
    await database.insert('water_settings', {
      'id': 1,
      'goal_ml': goalMl,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _createTemplates(Database db) => db.execute(
    'CREATE TABLE weekly_meal_templates (id TEXT PRIMARY KEY, '
    'name TEXT NOT NULL, meals TEXT NOT NULL, days TEXT NOT NULL)',
  );

  static Map<String, Object> _templateRow(MealTemplate template) => {
    'id': template.id,
    'name': template.name,
    'meals': jsonEncode(template.meals),
    'days': jsonEncode(template.days.toList()..sort()),
  };

  static Future<void> _migrateTemplates(Database db) async {
    final rows = await db.query('meal_templates', limit: 1);
    if (rows.isEmpty) return;
    final row = rows.single;
    for (final group in [
      (key: 'weekdays', name: 'Будни', days: {1, 2, 3, 4, 5}),
      (key: 'weekends', name: 'Выходные', days: {6, 7}),
    ]) {
      final meals = List<String>.from(
        jsonDecode(row[group.key] as String) as List,
      );
      if (listEquals(meals, defaultMeals)) continue;
      await db.insert(
        'weekly_meal_templates',
        _templateRow(
          MealTemplate(
            id: group.key,
            name: group.name,
            meals: meals,
            days: group.days,
          ),
        ),
      );
    }
  }

  Future<MealTemplates> loadTemplates() async {
    final rows = await database.query(
      'weekly_meal_templates',
      orderBy: 'rowid',
    );
    return MealTemplates(
      custom: [
        for (final row in rows)
          MealTemplate(
            id: row['id'] as String,
            name: row['name'] as String,
            meals: List<String>.from(
              jsonDecode(row['meals'] as String) as List,
            ),
            days: Set<int>.from(jsonDecode(row['days'] as String) as List),
          ),
      ],
    );
  }

  Future<void> saveTemplates(MealTemplates templates) async {
    await database.transaction((txn) async {
      final batch = txn.batch();
      batch.delete('weekly_meal_templates');
      for (final template in templates.custom) {
        batch.insert('weekly_meal_templates', _templateRow(template));
      }
      await batch.commit(noResult: true);
    });
  }

  static String dayKey(DateTime date) => DateTime(
    date.year,
    date.month,
    date.day,
  ).toIso8601String().split('T').first;

  Future<({UserProfile? profile, bool active})> loadProfile() async {
    final rows = await database.query('profile', limit: 1);
    if (rows.isEmpty) return (profile: null, active: false);
    final row = rows.single;
    final protein = row['manual_protein'] as int?;
    final fat = row['manual_fat'] as int?;
    final carbs = row['manual_carbs'] as int?;
    return (
      profile: UserProfile(
        name: row['name'] as String,
        email: row['email'] as String,
        age: row['age'] as int,
        sex: row['sex'] as String,
        heightCm: (row['height'] as num).toDouble(),
        weightKg: (row['weight'] as num).toDouble(),
        targetKg: (row['target'] as num).toDouble(),
        goal: Goal.values.byName(row['goal'] as String),
        calorieTarget: row['calories'] as int,
        manualCalorieTarget: row['manual_calories'] as int?,
        manualMacroTargets: protein != null && fat != null && carbs != null
            ? (protein: protein, fat: fat, carbs: carbs)
            : null,
        activityLevel: row['activity'] as String,
      ),
      active: row['active'] == 1,
    );
  }

  Future<void> saveProfile(UserProfile profile, {DateTime? weightDate}) async {
    await database.transaction((txn) async {
      await txn.insert('profile', {
        'id': 1,
        'name': profile.name,
        'email': profile.email,
        'age': profile.age,
        'sex': profile.sex,
        'height': profile.heightCm,
        'weight': profile.weightKg,
        'target': profile.targetKg,
        'goal': profile.goal.name,
        'calories': HealthCalculations.nutritionTargets(
          profile,
          useManual: false,
        ).calories,
        'manual_calories': profile.manualCalorieTarget,
        'manual_protein': profile.manualMacroTargets?.protein,
        'manual_fat': profile.manualMacroTargets?.fat,
        'manual_carbs': profile.manualMacroTargets?.carbs,
        'activity': profile.activityLevel,
        'active': 1,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (weightDate != null) {
        await _saveWeight(txn, WeightRecord(weightDate, profile.weightKg));
      }
    });
  }

  Future<void> signOut() async {
    await database.update('profile', {'active': 0});
  }

  static Map<String, Object?> _entryRow(FoodEntry entry) => {
    'entry_id': entry.id,
    'day': dayKey(entry.date),
    'meal': entry.meal,
    'grams': entry.grams,
    'product_id': entry.product.id,
    'product_name': entry.product.name,
    'kcal': entry.product.kcal,
    'protein': entry.product.protein,
    'fat': entry.product.fat,
    'carbs': entry.product.carbs,
    'barcode': entry.product.barcode,
  };

  Future<List<FoodEntry>> loadEntries() async {
    final rows = await database.query('food_entries', orderBy: 'sequence ASC');
    return [
      for (final row in rows)
        FoodEntry(
          id: row['entry_id'] as int,
          date: DateTime.parse(row['day'] as String),
          meal: row['meal'] as String,
          grams: (row['grams'] as num).toDouble(),
          product: Product(
            id: row['product_id'] as int,
            name: row['product_name'] as String,
            kcal: (row['kcal'] as num).toDouble(),
            protein: (row['protein'] as num).toDouble(),
            fat: (row['fat'] as num).toDouble(),
            carbs: (row['carbs'] as num).toDouble(),
            barcode: row['barcode'] as String,
          ),
        ),
    ];
  }

  Future<void> addEntries(List<FoodEntry> entries) async {
    final batch = database.batch();
    for (final entry in entries) {
      batch.insert('food_entries', _entryRow(entry));
    }
    await batch.commit(noResult: true);
  }

  Future<void> updatePortion(FoodEntry entry, double grams) async {
    final updated = await database.update(
      'food_entries',
      {'grams': grams},
      where: 'day = ? AND entry_id = ?',
      whereArgs: [dayKey(entry.date), entry.id],
    );
    if (updated != 1) throw StateError('Запись порции не найдена');
  }

  Future<void> deleteEntry(FoodEntry entry) async {
    await database.delete(
      'food_entries',
      where: 'day = ? AND entry_id = ?',
      whereArgs: [dayKey(entry.date), entry.id],
    );
  }

  Future<void> deleteMeal(DateTime date, String meal) async {
    await database.delete(
      'food_entries',
      where: 'day = ? AND meal = ?',
      whereArgs: [dayKey(date), meal],
    );
  }

  static const _selectWater = '''
    SELECT water.day, water.volume, water_additions.sequence,
           water_additions.amount_ml
    FROM water
    LEFT JOIN water_additions ON water_additions.sequence = (
      SELECT sequence FROM water_additions
      WHERE day = water.day
      ORDER BY sequence DESC LIMIT 1
    )
  ''';

  static WaterIntake _readWater(Map<String, Object?>? row) => (
    volumeMl: row?['volume'] as int? ?? 0,
    lastAddedMl: row?['amount_ml'] as int?,
  );

  Future<Map<String, WaterIntake>> loadWater() async => {
    for (final row in await database.rawQuery(_selectWater))
      row['day'] as String: _readWater(row),
  };

  Future<WaterIntake> addWater(DateTime date, int amountMl) =>
      _changeWater(date, additionMl: amountMl);

  Future<WaterIntake> undoWater(DateTime date) => _changeWater(date);

  Future<WaterIntake> _changeWater(DateTime date, {int? additionMl}) async {
    final key = dayKey(date);
    return database.transaction((txn) async {
      final rows = await txn.rawQuery('$_selectWater WHERE water.day = ?', [
        key,
      ]);
      final row = rows.firstOrNull;
      final current = _readWater(row);
      final appliedMl = additionMl?.clamp(0, 100000 - current.volumeMl);
      final int volume;
      if (appliedMl != null) {
        if (appliedMl == 0) return current;
        await txn.insert('water_additions', {
          'day': key,
          'amount_ml': appliedMl,
        });
        volume = current.volumeMl + appliedMl;
      } else {
        final lastAmount = current.lastAddedMl;
        if (lastAmount == null) return current;
        await txn.delete(
          'water_additions',
          where: 'sequence = ?',
          whereArgs: [row!['sequence']],
        );
        volume = current.volumeMl - lastAmount;
      }
      await txn.insert('water', {
        'day': key,
        'volume': volume,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final updated = await txn.rawQuery('$_selectWater WHERE water.day = ?', [
        key,
      ]);
      return _readWater(updated.single);
    });
  }
}
