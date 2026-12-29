import 'package:jne_household_app/database_helper.dart';
import 'package:sqflite/sqflite.dart';

/// Everything about a category that versions before 5.0 do not know. It lives
/// in its own table so that those versions can still share a database.
class CategoryOptions {
  int? id;
  final int categoryId;

  /// Key in `categoryIcons`, null while nothing was chosen.
  String? icon;

  /// A dynamic pot: its budget is the sum of its fixed costs in the interval,
  /// and manual expenses cannot be booked into it.
  bool fixedOnly;

  /// Start of the first interval whose leftover budget is carried over, null
  /// while the category does not carry anything over.
  DateTime? rolloverSince;

  CategoryOptions({this.id, required this.categoryId, this.icon, this.fixedOnly = false, this.rolloverSince});

  CategoryOptions.fromMap(Map<String, dynamic> values)
    : id = values["id"] as int?,
      categoryId = values["categoryId"] as int,
      icon = values["icon"] as String?,
      fixedOnly = dbBool(values["fixedOnly"]),
      rolloverSince = DateTime.tryParse(values["rolloverSince"] as String? ?? "");

  Map<String, dynamic> toMap() => {
    if (id != null) "id": id,
    "categoryId": categoryId,
    "icon": icon,
    "fixedOnly": fixedOnly ? 1 : 0,
    "rolloverSince": rolloverSince == null ? null : formatForSqlite(rolloverSince!),
  };

  Future<void> save({DatabaseExecutor? dbObj}) async {
    if (id == null) {
      id = await DatabaseHelper().genericInsert("categoryOptions", toMap(), dbObj: dbObj);
    } else {
      await DatabaseHelper().genericUpdate("categoryOptions", toMap(), dbObj: dbObj);
    }
  }

  Future<void> delete({DatabaseExecutor? dbObj}) async {
    if (id != null) await DatabaseHelper().genericDelete("categoryOptions", id!, dbObj: dbObj);
    id = null;
  }
}
