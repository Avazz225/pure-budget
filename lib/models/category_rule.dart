import 'package:jne_household_app/database_helper.dart';
import 'package:sqflite/sqflite.dart';

/// Suggests [categoryId] for every description that contains [pattern].
class CategoryRule {
  int? id;
  String pattern;
  int categoryId;
  int position;

  CategoryRule({this.id, required this.pattern, required this.categoryId, this.position = 0});

  CategoryRule.fromMap(Map<String, dynamic> values)
    : id = values["id"] as int?,
      pattern = values["pattern"] as String? ?? "",
      categoryId = values["categoryId"] as int,
      position = values["position"] as int? ?? 0;

  Map<String, dynamic> toMap() => {
    if (id != null) "id": id,
    "pattern": pattern,
    "categoryId": categoryId,
    "position": position,
  };

  bool matches(String description) =>
    pattern.trim().isNotEmpty && description.toLowerCase().contains(pattern.trim().toLowerCase());

  Future<void> save({DatabaseExecutor? dbObj}) async {
    if (id == null) {
      id = await DatabaseHelper().genericInsert("categoryRules", toMap(), dbObj: dbObj);
    } else {
      await DatabaseHelper().genericUpdate("categoryRules", toMap(), dbObj: dbObj);
    }
  }

  Future<void> delete({DatabaseExecutor? dbObj}) async {
    if (id != null) await DatabaseHelper().genericDelete("categoryRules", id!, dbObj: dbObj);
    id = null;
  }
}
