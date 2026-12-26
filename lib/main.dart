import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'repositories/inventory.dart';
import 'screens/home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final inv = await Inventory.open((await getApplicationDocumentsDirectory()).path);
  runApp(MaterialApp(title: 'Shop Ledger', home: Home(inv)));
}
