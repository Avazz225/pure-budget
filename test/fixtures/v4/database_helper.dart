// The parts of version 4.1.0 the frozen sync code depends on, reduced to what
// it uses. Do not fix.
import 'package:sqflite/sqflite.dart';

class DatabaseHelper {
  final Database db;
  DatabaseHelper(this.db);

  Future<Database> get database async => db;

  Future<Settings> getSettings() async => Settings(db, {...(await db.query('settings')).first});

  Future<void> resetDatabase([bool keepSettings = false]) async {
    for (final table in [
      'expenses', 'categories', 'autoexpenses', 'bankaccounts', 'categoryBudgets', 'editLog', 'intervals',
      'realizedCategoryBudgets', 'realizedBankaccounts', 'realizedAutoexpenses',
    ]) {
      await db.delete(table);
    }
  }

  Future<void> genericDelete(String table, int id) async {
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
    final entries = await db.query('editLog', where: 'affectedId = ? and affectedTable = ?', whereArgs: [id, table]);
    if (entries.isEmpty) {
      await db.insert('editLog', {'affectedTable': table, 'affectedId': id, 'type': 'delete'});
    } else {
      await db.delete('editLog', where: 'id = ?', whereArgs: [entries.first['id']]);
    }
  }
}

/// Saving writes back everything that was read before.
class Settings {
  final Database _db;
  final Map<String, Object?> _values;
  Settings(this._db, this._values);

  set lastProcessedBatchId(int value) => _values['lastProcessedBatchId'] = value;
  set isPro(bool value) => _values['isPro'] = value ? 1 : 0;
  Future<void> save() => _db.update('settings', _values);
}
