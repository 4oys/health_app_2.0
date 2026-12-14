import 'backup_api.dart';
import 'local_backup.dart';
import 'local_health_store.dart';

typedef _Row = Map<String, Object?>;
typedef _Rows = List<_Row>;

class DiarySync {
  const DiarySync(this.store);
  final LocalHealthStore store;

  Future<bool> sync(AccountSession session) async {
    const api = BackupApi();
    final local = await store.exportBackup();
    final base = await store.loadSyncBase();
    for (var attempt = 0; attempt < 3; attempt++) {
      final remote = await api.restore(session);
      final merged = remote == null
          ? local
          : mergeDiarySnapshots(base, local, remote);
      final remoteBody = remote == null ? null : _body(remote);
      try {
        if (!_same(merged, remoteBody)) {
          await api.save(
            session,
            merged,
            revision: remote?['revision'] as String?,
          );
        }
      } on BackupException catch (error) {
        if (error.status == 409 && attempt < 2) continue;
        rethrow;
      }
      if (!_same(merged, local)) {
        await store.restoreBackup(
          merged,
          accountEmail: session.email,
          markSynced: true,
        );
        return true;
      }
      await store.saveSyncBase(merged);
      return false;
    }
    return false;
  }
}

Map<String, Object?> _body(Map<String, Object?> snapshot) => {
  'version': 1,
  'tables': snapshot['tables'],
};

bool _same(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _same(a[key], b[key]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        List.generate(a.length, (i) => i).every((i) => _same(a[i], b[i]));
  }
  return a == b;
}

T? _pick<T>(T? before, T? local, T? remote) {
  if (_same(local, remote) || _same(remote, before)) return local;
  if (_same(local, before)) return remote;
  throw const BackupException(
    'Одна запись изменена на двух устройствах. '
    'Локальные данные сохранены, синхронизация приостановлена.',
    status: 409,
  );
}

_Rows _read(Map<String, Object?>? snapshot, String table) =>
    ((snapshot?['tables'] as Map?)?[table] as List? ?? const [])
        .map((row) => Map<String, Object?>.from(row as Map))
        .toList();

Map<String, Object?> mergeDiarySnapshots(
  Map<String, Object?>? base,
  Map<String, Object?> local,
  Map<String, Object?> remote,
) {
  final remoteBody = _body(remote);
  if (_same(local, remoteBody) || _same(base, remoteBody)) return local;
  if (_same(local, base)) return remoteBody;
  final tables = <String, _Rows>{};
  for (final (table, key) in const [
    ('profile', 'id'),
    ('food_entries', 'entry_id'),
    ('water_settings', 'id'),
    ('weight_history', 'day'),
    ('weekly_meal_templates', 'id'),
  ]) {
    Map<Object?, _Row> index(Map<String, Object?>? snapshot) => {
      for (final row in _read(snapshot, table))
        row[key]: row..remove('sequence'),
    };
    final old = index(base);
    final here = index(local);
    final there = index(remote);
    tables[table] = [
      for (final id in {...here.keys, ...there.keys})
        ?_pick(old[id], here[id], there[id]),
    ];
  }
  for (final (i, row) in tables['food_entries']!.indexed) {
    row['sequence'] = i + 1;
  }

  Map<Object?, (_Row?, _Rows)> water(Map<String, Object?>? snapshot) {
    final totals = {
      for (final row in _read(snapshot, 'water')) row['day']: row,
    };
    final additions = <Object?, _Rows>{};
    for (final row in _read(snapshot, 'water_additions')) {
      (additions[row['day']] ??= []).add(row..remove('sequence'));
    }
    return {
      for (final day in {...totals.keys, ...additions.keys})
        day: (totals[day], additions[day] ?? []),
    };
  }

  final oldWater = water(base);
  final localWater = water(local);
  final remoteWater = water(remote);
  final totals = <_Row>[];
  final additions = <_Row>[];
  for (final day in {...localWater.keys, ...remoteWater.keys}) {
    // Treat totals and undo history for a day as one unit.
    List<Object?>? value((_Row?, _Rows)? day) =>
        day == null ? null : [day.$1, day.$2];
    final selected = _pick(
      value(oldWater[day]),
      value(localWater[day]),
      value(remoteWater[day]),
    );
    if (selected == null) continue;
    if (selected[0] case final _Row row) totals.add(row);
    for (final row in selected[1] as _Rows) {
      additions.add({...row, 'sequence': additions.length + 1});
    }
  }
  totals.sort((a, b) => (a['day'] as String).compareTo(b['day'] as String));
  tables['water'] = totals;
  tables['water_additions'] = additions;
  tables['weight_history']!.sort(
    (a, b) => (a['day'] as String).compareTo(b['day'] as String),
  );
  return {'version': 1, 'tables': tables};
}
