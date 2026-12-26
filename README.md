# Shop Ledger

    flutter create . --platforms=android,ios
    flutter pub get
    flutter test
    flutter run

- Delete the generated test/widget_test.dart.
- Quantities are REAL, rounded to 3 decimals. Only `kg` allows fractions.
- Backups go to the app's documents folder. Uninstalling the app deletes them, so copy them to Drive with the share button.
- Sharing does not confirm an upload, so `drive_uploaded` stays 0.
- To sell or restock: search on Items, then use the item's menu.
