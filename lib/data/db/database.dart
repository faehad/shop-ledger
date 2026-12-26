import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _schema = [
  '''CREATE TABLE items(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE,
     unit TEXT NOT NULL, quantity REAL NOT NULL DEFAULT 0 CHECK(quantity>=0), updated_at TEXT NOT NULL)''',
  '''CREATE TABLE stock_in(id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INTEGER NOT NULL REFERENCES items(id),
     added_qty REAL NOT NULL CHECK(added_qty>0), received_at TEXT NOT NULL, note TEXT)''',
  '''CREATE TABLE sales(id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INTEGER NOT NULL REFERENCES items(id),
     sold_qty REAL NOT NULL CHECK(sold_qty>0), sold_at TEXT NOT NULL, note TEXT)''',
  '''CREATE TABLE adjustments(id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INTEGER NOT NULL REFERENCES items(id),
     delta_qty REAL NOT NULL, reason TEXT NOT NULL, target_month TEXT, created_at TEXT NOT NULL)''',
  '''CREATE TABLE monthly_locks(year_month TEXT PRIMARY KEY,
     status TEXT NOT NULL CHECK(status IN('OPEN','LOCKED')), locked_at TEXT)''',
  '''CREATE TABLE backup_logs(year_month TEXT PRIMARY KEY, file_name TEXT NOT NULL, local_path TEXT NOT NULL,
     drive_uploaded INTEGER NOT NULL DEFAULT 0, tx_count INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL)''',
];

const ledgers = {'sales': 'sold_at', 'stock_in': 'received_at', 'adjustments': 'created_at'};

Future<Database> openShop(String path) => databaseFactoryFfi.openDatabase(path,
    options: OpenDatabaseOptions(
      version: 1,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, _) async {
        for (final s in _schema) {
          await db.execute(s);
        }
        for (final e in ledgers.entries) {
          final t = e.key, d = e.value;
          await db.execute('CREATE INDEX ${t}_date ON $t($d)');
          await db.execute('CREATE INDEX ${t}_item ON $t(item_id)');
          // Locked months are protected by the database itself.
          for (final (op, row) in [('INSERT', 'NEW'), ('UPDATE', 'OLD'), ('UPDATE', 'NEW'), ('DELETE', 'OLD')]) {
            await db.execute('''CREATE TRIGGER ${t}_${op}_$row BEFORE $op ON $t
              WHEN EXISTS(SELECT 1 FROM monthly_locks WHERE status='LOCKED'
                AND year_month=substr($row.$d,1,7))
              BEGIN SELECT RAISE(ABORT,'Month is locked'); END''');
          }
        }
      },
      // Add onUpgrade steps here when version increases.
    ));
