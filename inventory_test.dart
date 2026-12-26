import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shop_ledger/repositories/inventory.dart';

void main() {
  late Inventory inv;
  late Directory dir;
  late DateTime now;
  late int id;
  setUp(() async {
    now = DateTime(2026, 1, 15);
    dir = await Directory.systemTemp.createTemp();
    inv = await Inventory.open(dir.path, clock: () => now);
    id = await inv.addItem('Pliers', 'piece');
    await inv.restock(id, 10);
  });
  tearDown(() async {
    await inv.db.close();
    await dir.delete(recursive: true);
  });
  Future<Object?> stock() async => (await inv.items()).single['quantity'];

  test('rejects negative stock and rolls back', () async {
    await expectLater(inv.sell(id, 12), throwsA(isA<ShopError>()));
    expect(await stock(), 10);
    expect(await inv.history('sales', '2026-01'), isEmpty);
  });

  test('open month edits; locked month needs adjustment', () async {
    await inv.sell(id, 2);
    final row = (await inv.history('sales', '2026-01')).single['id'] as int;
    await inv.correct('sales', row, 3);
    expect(await stock(), 7);
    now = DateTime(2026, 2, 5);
    await inv.rollover();
    await expectLater(inv.correct('sales', row, null), throwsA(isA<ShopError>()));
    await expectLater(inv.db.delete('sales'), throwsA(anything));
    await inv.adjust(id, 1, 'Miscounted', targetMonth: '2026-01');
    expect(await stock(), 8);
  });

  test('rollover is idempotent, including empty months', () async {
    now = DateTime(2026, 3, 2);
    await inv.rollover();
    await inv.rollover();
    final logs = await inv.db.query('backup_logs');
    expect(logs.single['year_month'], '2026-02');
    expect(logs.single['tx_count'], 0);
  });

  test('restore replaces, never merges', () async {
    final path = '${dir.path}/copy.db';
    await inv.snapshot(path);
    await inv.restock(id, 5);
    await inv.restore(path);
    await inv.restore(path);
    expect(await stock(), 10);
    expect((await inv.items()).length, 1);
  });
}
