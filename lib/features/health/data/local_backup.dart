import 'dart:convert';

import 'local_health_store.dart';

const _tables = {
  'profile': 'id',
  'food_entries': 'sequence',
  'water': 'day',
  'water_additions': 'sequence',
  'water_settings': 'id',
  'weight_history': 'day',
  'weekly_meal_templates': 'rowid',
};

extension LocalBackup on LocalHealthStore {
  Future<Map<String, Object?>> exportBackup() => database.transaction(
    (txn) async => {
      'version': 1,
      'tables': {
        for (final entry in _tables.entries)
          entry.key: await txn.query(entry.key, orderBy: entry.value),
      },
    },
  );

  Future<Map<String, Object?>?> loadSyncBase() async {
    final rows = await database.query(
      'app_settings',
      where: 'name = ?',
      whereArgs: ['sync_base'],
    );
    final value = rows.firstOrNull?['value'];
    return value is String
        ? Map<String, Object?>.from(jsonDecode(value) as Map)
        : null;
  }

  Future<void> saveSyncBase(Map<String, Object?> snapshot) async {
    await database.rawInsert(
      'INSERT OR REPLACE INTO app_settings(name, value) VALUES (?, ?)',
      ['sync_base', jsonEncode(snapshot)],
    );
  }

  Future<void> restoreBackup(
    Map<String, Object?> snapshot, {
    required String accountEmail,
    bool markSynced = false,
  }) async {
    final rawTables = snapshot['tables'];
    if (snapshot['version'] != 1 ||
        rawTables is! Map ||
        rawTables.length != _tables.length) {
      throw const FormatException('Unsupported backup');
    }
    await database.transaction((txn) async {
      final owner = await txn.query(
        'app_settings',
        where: 'name = ?',
        whereArgs: ['account_email'],
      );
      if (owner.isNotEmpty && owner.single['value'] != accountEmail) {
        throw StateError('A different account owns this local diary');
      }
      final batch = txn.batch();
      if (owner.isEmpty) {
        batch.insert('app_settings', {
          'name': 'account_email',
          'value': accountEmail,
        });
      }

      for (final table in _tables.keys) {
        final rows = rawTables[table];
        if (rows is! List || (table == 'profile' && rows.length != 1)) {
          throw const FormatException('Invalid backup table');
        }
        final columns = await txn.rawQuery('PRAGMA table_info($table)');
        final names = columns.map((column) => column['name'] as String).toSet();
        final requiredColumns = columns
            .where((column) => column['notnull'] == 1 || column['pk'] == 1)
            .map((column) => column['name'] as String);
        batch.delete(table);
        for (final value in rows) {
          if (value is! Map<String, Object?> ||
              value.keys.any((key) => !names.contains(key)) ||
              requiredColumns.any((key) => value[key] == null) ||
              value.values.any(
                (entry) => entry != null && entry is! String && entry is! num,
              )) {
            throw const FormatException('Invalid backup row');
          }
          final day = value['day'];
          if (day != null &&
              (day is! String || DateTime.tryParse(day) == null)) {
            throw const FormatException('Invalid backup date');
          }
          if (table == 'weekly_meal_templates') {
            List<String>.from(jsonDecode(value['meals'] as String) as List);
            List<int>.from(jsonDecode(value['days'] as String) as List);
          }
          batch.insert(
            table,
            table == 'profile' ? {...value, 'active': 1} : value,
          );
        }
      }
      if (markSynced) {
        batch.rawInsert(
          'INSERT OR REPLACE INTO app_settings(name, value) VALUES (?, ?)',
          [
            'sync_base',
            jsonEncode({'version': 1, 'tables': rawTables}),
          ],
        );
      }
      await batch.commit(noResult: true);
    });
  }
}
