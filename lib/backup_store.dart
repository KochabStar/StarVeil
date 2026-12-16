import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'backup.dart';
import 'catalog.dart';

typedef _Change = ({String? before, String? after});

class RestorePreview {
  RestorePreview._(
    this.created,
    this._changes,
    this.skipped, {
    this._pointHash,
  });

  final DateTime created;
  final Map<RecordKey, _Change> _changes;
  final int skipped;
  final String? _pointHash;
  bool get undo => _pointHash != null;

  bool get hasChanges => _changes.isNotEmpty;
  int get added => _changes.values.where((c) => c.before == null).length;
  int get removed => _changes.values.where((c) => c.after == null).length;
  int get replaced => _changes.length - added - removed;

  Map<String, int> get counts {
    final result = <String, int>{};
    for (final key in _changes.keys) {
      result.update(key.category, (n) => n + 1, ifAbsent: () => 1);
    }
    return result;
  }

  Iterable<String> get addresses => _changes.entries
      .where((e) => isAddress(e.key.category))
      .map((e) => jsonDecode(e.value.after ?? e.value.before!) as String);
}

String _hash(String data) => sha256.convert(utf8.encode(data)).toString();

/// 只处理可迁移的记录。恢复点保存在同一数据库中，永远不进入下一份备份。
class BackupStore {
  BackupStore(this._db, this._reload);

  final Database _db;
  final void Function() _reload;

  BackupRows _read() {
    final args = backupCategories.keys.toList();
    final placeholders = List.filled(args.length, '?').join(',');
    final rows = _db.select(
      'SELECT category,id,data FROM library WHERE category IN ($placeholders) ORDER BY rowid',
      args,
    );
    return {
      for (final row in rows)
        (category: row['category'] as String, id: row['id'] as String):
            row['data'] as String,
    };
  }

  BackupSnapshot capture({Set<Uri> publicUrls = const {}}) =>
      BackupSnapshot.capture(_read(), publicUrls: publicUrls);

  RestorePreview preview(BackupSnapshot snapshot) {
    final local = _read();
    final portable = BackupSnapshot.capture(local).rows;
    final changes = <RecordKey, _Change>{};
    int skipped = 0;
    for (final entry in snapshot.rows.entries) {
      final key = entry.key;
      final old = local[key];
      if (old == entry.value || portable[key] == entry.value) continue;
      // 已配置的订阅可能含有设备专用的地址，不能被远端重定向。
      if (old != null &&
          (isAddress(key.category) || !portable.containsKey(key))) {
        skipped++;
        continue;
      }
      changes[key] = (before: old, after: entry.value);
    }
    return RestorePreview._(snapshot.created, changes, skipped);
  }

  String? get _point =>
      _db
              .select(
                "SELECT data FROM library WHERE category='restorePoint' AND id='last'",
              )
              .firstOrNull?['data']
          as String?;

  bool get canUndo => _db
      .select(
        "SELECT 1 FROM library WHERE category='restorePoint' AND id='last'",
      )
      .isNotEmpty;

  RestorePreview previewUndo() {
    final raw = _point;
    if (raw == null) throw const FormatException('没有可用的恢复点');
    final point = jsonDecode(raw) as Json;
    final local = _read();
    final changes = <RecordKey, _Change>{};
    int skipped = 0;
    for (final row in point['records'] as List) {
      final key = (category: row[0] as String, id: row[1] as String);
      final current = local[key];
      // 后续新写入的进度、收藏或设置优先保留。
      if (!backupCategories.containsKey(key.category) ||
          current == null ||
          _hash(current) != row[3]) {
        skipped++;
        continue;
      }
      changes[key] = (before: current, after: row[2] as String?);
    }
    return RestorePreview._(
      DateTime.parse(point['created']),
      changes,
      skipped,
      pointHash: _hash(raw),
    );
  }

  void apply(RestorePreview preview) {
    if (!preview.hasChanges) return;
    _db.execute('BEGIN IMMEDIATE');
    try {
      if (preview.undo && preview._pointHash != _hash(_point ?? '')) {
        throw const FormatException('恢复点已变更，请重新预览');
      }
      final local = _read();
      final changes = preview._changes.entries;
      if (changes.any((e) => local[e.key] != e.value.before)) {
        throw const FormatException('预览后片库已更改，请重新预览');
      }
      if (preview.undo) {
        _db.execute(
          "DELETE FROM library WHERE category='restorePoint' AND id='last'",
        );
      } else {
        final point = {
          'created': DateTime.now().toUtc().toIso8601String(),
          'records': [
            for (final e in changes)
              [e.key.category, e.key.id, e.value.before, _hash(e.value.after!)],
          ],
        };
        _db.execute(
          "INSERT OR REPLACE INTO library VALUES('restorePoint','last',?)",
          [jsonEncode(point)],
        );
      }
      for (final e in changes) {
        final args = [e.key.category, e.key.id];
        if (e.value.after == null) {
          _db.execute('DELETE FROM library WHERE category=? AND id=?', args);
        } else {
          _db.execute(
            'INSERT INTO library VALUES(?,?,?) ON CONFLICT(category,id) DO UPDATE SET data=excluded.data',
            [...args, e.value.after],
          );
        }
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    _reload();
  }
}
