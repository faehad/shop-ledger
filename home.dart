import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../repositories/inventory.dart';

typedef Row_ = Map<String, Object?>;

class Home extends StatefulWidget {
  const Home(this.inv, {super.key});
  final Inventory inv;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  Inventory get inv => widget.inv;
  int tab = 0;
  String search = '', period = month(DateTime.now());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    run(roll);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) run(roll);
  }

  void say(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  Future<void> roll() async {
    final warning = await inv.rollover();
    if (warning != null && mounted) say(warning);
  }

  Future<void> run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) say('$e');
    }
    if (mounted) setState(() {});
  }

  /// Small form dialog; returns null on cancel.
  Future<List<String>?> ask(String title, Map<String, String> fields) {
    final c = [for (final v in fields.values) TextEditingController(text: v)];
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, label) in fields.keys.indexed)
              TextField(controller: c[i], decoration: InputDecoration(labelText: label)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, [for (final x in c) x.text.trim()]), child: const Text('Save')),
        ],
      ),
    );
  }

  double num_(String s) => double.tryParse(s) ?? (throw ShopError('Invalid number'));

  Future<void> itemAction(Row_ i, String action) => run(() async {
        final id = i['id'] as int;
        final title = '$action: ${i['name']} (${i['quantity']} ${i['unit']})';
        final v = await ask(title, {
          action == 'Adjust' ? 'Change (+/-)' : 'Quantity': '',
          if (action == 'Restock') 'Date (YYYY-MM-DD)': day(DateTime.now()),
          action == 'Adjust' ? 'Reason' : 'Note': '',
          if (action == 'Adjust') 'Month being corrected (YYYY-MM)': '',
        });
        if (v == null) return;
        await roll();
        if (action == 'Sell') await inv.sell(id, num_(v[0]), note: v[1]);
        if (action == 'Restock') {
          final d = DateTime.tryParse(v[1]) ?? (throw ShopError('Invalid date'));
          await inv.restock(id, num_(v[0]), date: d, note: v[2]);
        }
        if (action == 'Adjust') await inv.adjust(id, num_(v[0]), v[1], targetMonth: v[2].isEmpty ? null : v[2]);
        if (mounted) say('Saved');
      });

  Widget future<T>(Future<T> f, Widget Function(T) build) => FutureBuilder<T>(
      future: f,
      builder: (_, s) => s.hasData ? build(s.data as T) : const Center(child: CircularProgressIndicator()));

  Widget itemsTab() => Column(children: [
        TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search items'),
            onChanged: (v) => setState(() => search = v)),
        Expanded(
          child: future(inv.items(search), (List<Row_> rows) => ListView(children: [
                for (final i in rows)
                  ListTile(
                    title: Text('${i['name']}'),
                    subtitle: Text('${i['quantity']} ${i['unit']}'),
                    trailing: PopupMenuButton<String>(
                      onSelected: (a) => itemAction(i, a),
                      itemBuilder: (_) => [
                        for (final a in ['Sell', 'Restock', 'Adjust']) PopupMenuItem(value: a, child: Text(a)),
                      ],
                    ),
                  ),
              ])),
        ),
      ]);

  Future<void> edit(String table, Row_ r) => run(() async {
        final col = table == 'sales' ? 'sold_qty' : 'added_qty';
        final v = await ask('Edit ${r['name']} (0 = void)', {'Quantity': '${r[col]}'});
        if (v == null) return;
        await roll();
        final q = num_(v[0]);
        await inv.correct(table, r['id'] as int, q == 0 ? null : q);
      });

  Widget log(String table, String label, String prefix) => future(inv.history(table, prefix), (List<Row_> rows) {
        final col = {'sales': 'sold_qty', 'stock_in': 'added_qty', 'adjustments': 'delta_qty'}[table]!;
        final totals = <String, double>{};
        for (final r in rows) {
          final k = '${r['name']} (${r['unit']})';
          totals[k] = (totals[k] ?? 0) + (r[col] as double);
        }
        return ExpansionTile(initiallyExpanded: true, title: Text('$label (${rows.length})'), children: [
          for (final t in totals.entries) ListTile(dense: true, title: Text('Total ${t.key}: ${t.value.toStringAsFixed(3)}')),
          for (final r in rows)
            ListTile(
              title: Text('${r['name']}: ${r[col]} ${r['unit']}'),
              subtitle: Text([r['sold_at'] ?? r['received_at'] ?? r['created_at'], r['reason'] ?? r['note'], r['target_month']]
                  .where((x) => x != null && x != '').join(' · ')),
              onTap: table == 'adjustments' ? null : () => edit(table, r),
            ),
        ]);
      });

  Widget historyTab() => ListView(children: [
        ListTile(title: Text('Showing $period'), trailing: Wrap(children: [
          TextButton(
              onPressed: () async {
                final d = await showDatePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime.now());
                if (d != null) setState(() => period = day(d));
              },
              child: const Text('Day')),
          TextButton(
              onPressed: () => run(() async {
                    final v = await ask('Month', {'YYYY-MM': period.substring(0, 7)});
                    if (v != null) period = v[0];
                  }),
              child: const Text('Month')),
        ])),
        log('sales', 'Sold', period),
        log('stock_in', 'Restocked', period),
      ]);

  Widget backupsTab() {
    final d = Directory(inv.backupDir);
    final files = d.existsSync() ? d.listSync().whereType<File>().where((f) => f.path.endsWith('.db')).toList() : <File>[];
    return ListView(children: [
      ListTile(
          leading: const Icon(Icons.save),
          title: const Text('Back up now'),
          onTap: () => run(() => inv.snapshot('${inv.backupDir}/manual_${DateTime.now().millisecondsSinceEpoch}.db'))),
      for (final f in files)
        ListTile(
          title: Text(f.uri.pathSegments.last),
          trailing: Wrap(children: [
            IconButton(icon: const Icon(Icons.share), onPressed: () => run(() async => Share.shareXFiles([XFile(f.path)]))),
            IconButton(
                icon: const Icon(Icons.restore),
                onPressed: () => run(() async {
                      final v = await ask('Replace all data? Type RESTORE', {'Confirm': ''});
                      if (v?.first != 'RESTORE') return;
                      await inv.restore(f.path);
                      await roll();
                    })),
          ]),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Shop Ledger')),
        body: switch (tab) {
          0 => itemsTab(),
          1 => historyTab(),
          2 => ListView(children: [log('adjustments', 'Adjustments', '')]),
          _ => backupsTab(),
        },
        floatingActionButton: tab != 0
            ? null
            : FloatingActionButton(
                child: const Icon(Icons.add),
                onPressed: () => run(() async {
                  final v = await ask('New item', {'Name': '', 'Unit (piece, pack, kg)': 'piece'});
                  if (v != null) await inv.addItem(v[0], v[1]);
                }),
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.inventory), label: 'Items'),
            NavigationDestination(icon: Icon(Icons.history), label: 'History'),
            NavigationDestination(icon: Icon(Icons.tune), label: 'Adjustments'),
            NavigationDestination(icon: Icon(Icons.backup), label: 'Backups'),
          ],
        ),
      );
}
