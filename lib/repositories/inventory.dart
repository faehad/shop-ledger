import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../data/db/database.dart';

class ShopError implements Exception {
  ShopError(this.message);
  final String message;
  @override
  String toString() => message;
}

String day(DateTime d) => d.toIso8601String().substring(0, 10);
String month(DateTime d) => day(d).substring(0, 7);
double _r(num v) => (v * 1000).round() / 1000;

class Inventory {
  Inventory(this.db, this.dir, {this.clock = DateTime.now});
  Database db;
  final String dir;
  final DateTime Function() clock;
  String get dbPath => p.join(dir, 'shop.db');
  String get backupDir => p.join(dir, 'backups');

  static Future<Inventory> open(String dir, {DateTime Function() clock = DateTime.now}) async =>
      Inventory(await openShop(p.join(dir, 'shop.db')), dir, clock: clock);

  // sqflite uses BEGIN IMMEDIATE; a thrown error rolls everything back.
  Future<T> _tx<T>(Future<T> Function(Transaction) f) => db.transaction(f);

  void _qty(double q, String unit) {
    if (!q.isFinite || _r(q) <= 0) throw ShopError('Enter a quantity above 0');
    if (unit != 'kg' && q != q.roundToDouble()) throw ShopError('$unit needs a whole number');
  }

  Future<Map<String, Object?>> _item(Transaction t, int id) async =>
      (await t.query('items', where: 'id=?', whereArgs: [id])).single;

  Future<void> _move(Transaction t, int id, double delta) async {
    final have = (await _item(t, id))['quantity'] as double;
    final next = _r(have + delta);
    if (next < 0) throw ShopError('Not enough stock: only $have remaining');
    await t.update('items', {'quantity': next, 'updated_at': clock().toIso8601String()},
        where: 'id=?', whereArgs: [id]);
  }

  Future<void> _open(Transaction t, String date) async {
    final m = date.substring(0, 7);
    final locked = await t.query('monthly_locks', where: "year_month=? AND status='LOCKED'", whereArgs: [m]);
    if (m.compareTo(month(clock())) < 0 || locked.isNotEmpty) throw ShopError('$m is locked. Use an adjustment.');
    if (date.compareTo(day(clock())) > 0) throw ShopError('Date is in the future');
  }

  Future<int> addItem(String name, String unit) {
    if (name.trim().isEmpty) throw ShopError('Name is required');
    return db.insert('items', {'name': name.trim(), 'unit': unit, 'updated_at': clock().toIso8601String()});
  }

  Future<void> sell(int id, double q, {String? note}) => _record('sales', id, q, day(clock()), note);
  Future<void> restock(int id, double q, {DateTime? date, String? note}) =>
      _record('stock_in', id, q, day(date ?? clock()), note);

  Future<void> _record(String table, int id, double q, String date, String? note) => _tx((t) async {
        _qty(q, (await _item(t, id))['unit'] as String);
        await _open(t, date);
        final sale = table == 'sales';
        await _move(t, id, sale ? -q : q);
        await t.insert(table, {
          'item_id': id, sale ? 'sold_qty' : 'added_qty': _r(q), ledgers[table]!: date, 'note': note,
        });
      });

  /// Edit an open-month sale or restock; q == null voids it.
  Future<void> correct(String table, int rowId, double? q) => _tx((t) async {
        final row = (await t.query(table, where: 'id=?', whereArgs: [rowId])).single;
        await _open(t, row[ledgers[table]!] as String);
        final id = row['item_id'] as int;
        final col = table == 'sales' ? 'sold_qty' : 'added_qty';
        if (q != null) _qty(q, (await _item(t, id))['unit'] as String);
        final diff = (q ?? 0) - (row[col] as double);
        await _move(t, id, table == 'sales' ? -diff : diff);
        if (q == null) {
          await t.delete(table, where: 'id=?', whereArgs: [rowId]);
        } else {
          await t.update(table, {col: _r(q)}, where: 'id=?', whereArgs: [rowId]);
        }
      });

  Future<void> adjust(int id, double delta, String reason, {String? targetMonth}) => _tx((t) async {
        _qty(delta.abs(), (await _item(t, id))['unit'] as String);
        if (reason.trim().isEmpty) throw ShopError('Reason is required');
        await _open(t, day(clock()));
        await _move(t, id, delta);
        await t.insert('adjustments', {
          'item_id': id, 'delta_qty': _r(delta), 'reason': reason.trim(),
          'target_month': targetMonth, 'created_at': clock().toIso8601String(),
        });
      });

  Future<List<Map<String, Object?>>> items([String q = '']) =>
      db.query('items', where: 'instr(lower(name), lower(?)) > 0 OR ?=\'\'', whereArgs: [q, q], orderBy: 'name');

  /// prefix is YYYY-MM for a month or YYYY-MM-DD for one day.
  Future<List<Map<String, Object?>>> history(String table, String prefix) => db.rawQuery(
      'SELECT x.*, i.name, i.unit FROM $table x JOIN items i ON i.id=x.item_id '
      'WHERE x.${ledgers[table]} LIKE ? ORDER BY x.${ledgers[table]} DESC', ['$prefix%']);

  Future<void> snapshot(String path) async {
    await Directory(p.dirname(path)).create(recursive: true);
    final tmp = File('$path.tmp');
    if (await tmp.exists()) await tmp.delete();
    await db.execute('VACUUM INTO ?', [tmp.path]);
    await tmp.rename(path);
  }

  /// Call on launch and resume. Returns a warning, or null.
  Future<String?> rollover() async {
    final now = clock();
    for (final e in ledgers.entries) {
      final last = (await db.rawQuery('SELECT max(${e.value}) m FROM ${e.key}')).single['m'] as String?;
      if (now.year < 2026 || (last != null && last.substring(0, 10).compareTo(day(now)) > 0)) {
        return 'Check the device date: it is earlier than expected. No month was locked.';
      }
    }
    final prev = month(DateTime(now.year, now.month - 1));
    await _tx((t) async {
      final months = {prev};
      for (final e in ledgers.entries) {
        final rows = await t.rawQuery('SELECT DISTINCT substr(${e.value},1,7) m FROM ${e.key}');
        months.addAll(rows.map((r) => r['m'] as String).where((m) => m.compareTo(month(now)) < 0));
      }
      for (final m in months) {
        await t.insert('monthly_locks', {'year_month': m, 'status': 'LOCKED', 'locked_at': now.toIso8601String()},
            conflictAlgorithm: ConflictAlgorithm.ignore);
        await t.update('monthly_locks', {'status': 'LOCKED', 'locked_at': now.toIso8601String()},
            where: "year_month=? AND status='OPEN'", whereArgs: [m]);
      }
    });
    if ((await db.query('backup_logs', where: 'year_month=?', whereArgs: [prev])).isNotEmpty) return null;
    final name = 'shop_backup_$prev.db';
    final path = p.join(backupDir, name);
    // Never overwrite an existing monthly file (matters after a restore).
    if (!await File(path).exists()) await snapshot(path);
    var count = 0;
    for (final t in ledgers.keys) {
      count += (await history(t, prev)).length;
    }
    await db.insert('backup_logs', {
      'year_month': prev, 'file_name': name, 'local_path': path,
      'tx_count': count, 'created_at': now.toIso8601String(),
    });
    return null;
  }

  /// Replaces the whole database; nothing is merged.
  Future<void> restore(String source) async {
    final check = await databaseFactoryFfi.openDatabase(source, options: OpenDatabaseOptions(readOnly: true));
    try {
      final ok = await check.rawQuery('PRAGMA integrity_check');
      final tables = await check.rawQuery("SELECT name FROM sqlite_master WHERE name IN('items','sales','stock_in')");
      if (ok.first.values.first != 'ok' || tables.length != 3) throw ShopError('Not a valid shop backup');
    } finally {
      await check.close();
    }
    await snapshot(p.join(backupDir, 'pre_restore_${clock().millisecondsSinceEpoch}.db'));
    final staged = await File(source).copy('$dbPath.restore');
    await db.close();
    try {
      await staged.rename(dbPath);
    } finally {
      db = await openShop(dbPath);
    }
  }
}
