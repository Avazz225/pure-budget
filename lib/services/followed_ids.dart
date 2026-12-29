import 'package:jne_household_app/models/budget_state.dart';

/// A sync may give rows new ids while an editor is open. This knows the current
/// id of a row that was read when it was created.
class FollowedIds {
  final BudgetState _state;
  final List<Map<String, Map<int, int>>> _changes = [];
  Map<String, Map<int, int>> _seen;

  FollowedIds(this._state) : _seen = _state.sharedDb.lastIdChanges {
    _state.addListener(_check);
  }

  void _check() {
    final latest = _state.sharedDb.lastIdChanges;
    if (identical(latest, _seen)) return;
    _seen = latest;
    _changes.add(latest);
  }

  int current(String table, int id) => _changes.fold(id, (id, change) => change[table]?[id] ?? id);

  void dispose() => _state.removeListener(_check);
}
