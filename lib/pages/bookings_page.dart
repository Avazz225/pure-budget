import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/category_icons.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/pages/bank_import_page.dart';
import 'package:jne_household_app/pages/quick_add.dart';
import 'package:jne_household_app/pages/rules_page.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/services/expense_search.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/expense_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/move_dialog.dart';
import 'package:provider/provider.dart';

/// "1 Buchung" or "12 Buchungen".
String bookingsCount(int count) =>
  count == 1 ? I18n.translate("oneBooking") : I18n.translate("bookingsCount", placeholders: {"count": NumberFormat.decimalPattern(I18n.comma() ? "de" : "en").format(count)});

/// "12. Dezember", with the year if it is not the current one.
String dayLabel(DateTime day, {bool relative = false}) {
  final locale = I18n.getLocaleString();
  final now = DateTime.now();
  final text = (day.year == now.year ? DateFormat.MMMMd(locale) : DateFormat.yMMMMd(locale)).format(day);
  if (!relative) return text;
  if (DateUtils.isSameDay(day, now)) return "${I18n.translate("today")}, $text";
  if (DateUtils.isSameDay(day, DateTime(now.year, now.month, now.day - 1))) return "${I18n.translate("yesterday")}, $text";
  return text;
}

/// "Dezember" for a whole month, otherwise first and last day.
String intervalLabel(DateTime start, DateTime end) {
  final locale = I18n.getLocaleString();
  if (start.day == 1 && end == DateTime(start.year, start.month + 1)) {
    return (start.year == DateTime.now().year ? DateFormat.MMMM(locale) : DateFormat.yMMMM(locale)).format(start);
  }
  final last = DateTime(end.year, end.month, end.day - 1);
  final format = start.year == DateTime.now().year ? DateFormat.MMMd(locale) : DateFormat.yMMMd(locale);
  return "${format.format(start)} \u2013 ${format.format(last)}";
}

typedef _Range = ({DateTime start, DateTime end});

enum _Period { interval, all, custom }

/// A category as the list shows it, also when it was deleted.
typedef _CategoryLook = ({String name, Color color, IconData icon});

class BookingsPage extends StatefulWidget {
  const BookingsPage({super.key});

  @override
  State<BookingsPage> createState() => _BookingsPageState();
}

class _BookingsPageState extends State<BookingsPage> {
  static const _pageSize = 100;

  BudgetState? _state;
  final _searchText = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  Timer? _debounce;

  _Period _period = _Period.interval;
  _Range? _custom;

  /// Null follows the account filter of the app.
  String? _account;
  Set<int> _categories = {};
  double? _min;
  double? _max;
  bool? _fixed;

  Map<int, _CategoryLook> _looks = {};
  ExpenseSearch? _search;
  ExpenseSummary _summary = const ExpenseSummary();
  List<Expense> _rows = [];

  /// [_rows] with the day (yyyy-MM-dd) in front of its first booking.
  List<Object> _items = [];
  bool _complete = false;

  /// Set after a filter changed: the pages loaded so far no longer matter.
  bool _firstPage = true;
  bool _loadingMore = false;
  bool _loaded = false;
  int _run = 0;

  Expense? _selected;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    bookingsSearchRequested.addListener(_onSearchRequested);
    if (bookingsSearchRequested.value) WidgetsBinding.instance.addPostFrameCallback((_) => _onSearchRequested());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = context.read<BudgetState>();
    if (state == _state) return;
    _state?.removeListener(_reload);
    _state = state..addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    _state?.removeListener(_reload);
    bookingsSearchRequested.removeListener(_onSearchRequested);
    _debounce?.cancel();
    _searchText.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── Data ───────────────────────────────────────────────────────────────────

  BudgetState get state => _state!;
  String get _accountFilter => _account ?? state.settings.filterBudget;

  PBInterval? get _interval => state.budgetRanges.isEmpty ? null : state.budgetRanges[state.range.clamp(0, state.budgetRanges.length - 1)];

  _Range? get _range => switch (_period) {
    _Period.all => null,
    _Period.custom => _custom,
    _Period.interval => _interval == null ? null : (start: _interval!.start, end: _interval!.end),
  };

  void _onSearchRequested() {
    if (!bookingsSearchRequested.value || !mounted) return;
    bookingsSearchRequested.value = false;
    _searchFocus.requestFocus();
    _searchText.selection = TextSelection(baseOffset: 0, extentOffset: _searchText.text.length);
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _refilter);
    // shows or hides the button that empties the field
    setState(() {});
  }

  void _filter(VoidCallback change) {
    setState(change);
    _refilter();
  }

  void _setRows(List<Expense> rows) {
    _rows = rows;
    _items = [];
    String? day;
    for (final expense in rows) {
      final date = formatForSqlite(expense.date).substring(0, 10);
      if (date != day) _items.add(day = date);
      _items.add(expense);
    }
  }

  void _refilter() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _firstPage = true;
    _reload();
  }

  Future<void> _reload() async {
    final run = ++_run;
    final categories = await DatabaseHelper().getCategoriesPlain();
    final names = {for (final c in categories) c.id!: c.id == -1 ? I18n.translate("unassigned") : c.name};
    if (!mounted || run != _run) return;
    final accounts = accountsOfFilter(_accountFilter, state.bankAccounts);
    final search = ExpenseSearch(
      ExpenseFilter(text: _searchText.text, from: _range?.start, to: _range?.end, accounts: accounts, categories: _categories, min: _min, max: _max, fixed: _fixed),
      categoryNames: names,
      accountNames: {for (final a in state.bankAccounts) a.id!: a.name},
    );
    // keeps the place in the list
    final limit = _firstPage || _rows.length < _pageSize ? _pageSize : _rows.length;
    final (summary, rows) = await (search.summary(), search.page(limit: limit)).wait;
    if (!mounted || run != _run) return;
    setState(() {
      _looks = {
        for (final c in categories)
          c.id!: (name: names[c.id]!, color: hexToColor(c.color), icon: categoryIcon(state.categoryOptions[c.id]?.icon, name: c.name, unassigned: c.id == -1)),
      };
      _search = search;
      _summary = summary;
      _setRows(rows);
      _firstPage = false;
      _complete = rows.length < limit;
      _loaded = true;
      _loadingMore = false;
      if (_selected != null) {
        final current = rows.where((e) => e.id == _selected!.id).firstOrNull;
        if (current != null || !_dirty) _selected = current;
      }
    });
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 1200) _loadMore();
  }

  Future<void> _loadMore() async {
    if (_complete || _loadingMore || _rows.isEmpty) return;
    _loadingMore = true;
    final run = _run;
    final rows = await _search!.page(after: _rows.last, limit: _pageSize);
    if (!mounted || run != _run) return;
    setState(() {
      _setRows([..._rows, ...rows]);
      _complete = rows.length < _pageSize;
      _loadingMore = false;
    });
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  _CategoryLook _look(int id) => _looks[id] ?? (name: I18n.translate("unassigned"), color: Colors.grey, icon: unassignedIcon);
  String _accountName(int id) => state.bankAccounts.where((a) => a.id == id).firstOrNull?.name ?? "";

  Future<bool> _mayLeaveEditor() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(I18n.translate("discardChanges")),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(I18n.translate("cancel"))),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: context.pb.danger),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(I18n.translate("discard")),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  Future<void> _open(Expense expense) async {
    if (context.hasDetailPane) {
      if (expense.id == _selected?.id || !await _mayLeaveEditor() || !mounted) return;
      _dirty = false;
      setState(() => _selected = expense);
      return;
    }
    final category = state.categories.where((c) => c.categoryId == expense.categoryId).firstOrNull;
    await showExpenseDialog(
      context: context,
      category: category?.category ?? _look(expense.categoryId).name,
      categoryId: expense.categoryId,
      expense: Expense(expense.toMap()),
      accountId: expense.accountId.toString(),
      bankAccounts: state.bankAccounts,
      bankAccoutCount: state.bankAccounts.length,
      overrideBankAccount: category?.overrideBankAccount,
    );
  }

  Future<void> _delete(Expense expense) async {
    final messenger = ScaffoldMessenger.of(context);
    final wide = context.isWide;
    if (expense.id == _selected?.id) _dirty = false;
    setState(() => _setRows(_rows.where((e) => e.id != expense.id).toList()));
    await state.deleteExpense(expense);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        persist: false,
        duration: const Duration(seconds: 6),
        width: wide ? 440 : null,
        content: Text(I18n.translate("expenseDeleted", placeholders: {"name": _title(expense)})),
        action: SnackBarAction(label: I18n.translate("undo"), onPressed: () => restoreExpense(state, expense)),
      ));
  }

  Future<void> _move(Expense expense) =>
    showMoveDialog(context: context, categoryId: expense.categoryId, targetId: expense.id!, autoExpense: false, accountId: expense.accountId, fixedCost: expense.auto);

  void _createRule(Expense expense) =>
    createRuleFrom(context, description: expense.description, categoryId: expense.categoryId);

  Future<void> _showMenu(Expense expense, Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        _menuItem(Icons.edit_outlined, "editEntry", () => _open(expense)),
        _menuItem(Icons.swap_horiz_rounded, "moveEntry", () => _move(expense)),
        if (expense.description.trim().isNotEmpty) _menuItem(Icons.rule_rounded, "createRuleFrom", () => _createRule(expense)),
        _menuItem(Icons.delete_outline_rounded, "delete", () => _delete(expense)),
      ],
    );
    if (mounted) action?.call();
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  // ── Filters ────────────────────────────────────────────────────────────────

  Future<void> _pickPeriod() async {
    final interval = _interval;
    final ranges = state.budgetRanges;
    final choice = await showChoiceSheet<Object>(
      context,
      title: I18n.translate("planPeriod"),
      items: {
        for (final range in ranges) range: intervalLabel(range.start, range.end),
        _Period.all: I18n.translate("allTime"),
        _Period.custom: I18n.translate("customRange"),
      },
      selected: _period == _Period.interval ? interval : _period == _Period.custom ? ranges.where((r) => r.start == _custom?.start && r.end == _custom?.end).firstOrNull ?? _period : _period,
    );
    if (choice == null || !mounted) return;
    if (choice is PBInterval) {
      _filter(() {
        _period = choice == interval ? _Period.interval : _Period.custom;
        _custom = (start: choice.start, end: choice.end);
      });
    } else if (choice == _Period.all) {
      _filter(() => _period = _Period.all);
    } else {
      final now = DateTime.now();
      final start = _range?.start ?? DateTime(now.year, now.month);
      final end = _range?.end ?? DateTime(now.year, now.month, now.day + 1);
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        initialDateRange: DateTimeRange(start: start, end: DateTime(end.year, end.month, end.day - 1)),
        locale: Locale(I18n.getLocaleString()),
      );
      if (picked == null) return;
      _filter(() {
        _period = _Period.custom;
        _custom = (start: picked.start, end: DateTime(picked.end.year, picked.end.month, picked.end.day + 1));
      });
    }
  }

  Future<void> _pickCategories() async {
    // deleted categories can still have bookings, the ones in use come first
    final known = state.categories.map((c) => c.categoryId).toList();
    final ids = [...known, ..._looks.keys.where((id) => !known.contains(id))];
    final picked = await showPBSheet<Set<int>>(context, (_) => _CategoryFilterSheet(looks: {for (final id in ids) id: _look(id)}, selected: _categories));
    if (picked != null) _filter(() => _categories = picked);
  }

  Future<void> _pickAccount() async {
    final choice = await showChoiceSheet<String>(
      context,
      title: I18n.translate("filterBankAccount"),
      items: {"*": I18n.translate("allAcc"), for (final a in state.bankAccounts) a.id.toString(): a.name},
      selected: _accountFilter,
    );
    if (choice != null) _filter(() => _account = choice);
  }

  Future<void> _pickAmount() async {
    final picked = await showPBSheet<(double?, double?)>(context, (_) => _AmountFilterSheet(min: _min, max: _max));
    if (picked == null) return;
    _filter(() {
      _min = picked.$1;
      _max = picked.$2;
    });
  }

  Future<void> _pickKind() async {
    final choice = await showChoiceSheet<bool>(
      context,
      title: I18n.translate("bookingKind"),
      items: {false: I18n.translate("manualOnly"), true: I18n.translate("fixedCost")},
      selected: _fixed,
    );
    if (choice != null) _filter(() => _fixed = choice);
  }

  bool get _hasFilter => _searchText.text.trim().isNotEmpty || _period == _Period.custom || _categories.isNotEmpty || _min != null || _max != null || _fixed != null || (_account ?? state.settings.filterBudget) != state.settings.filterBudget;

  void _resetFilters() {
    _debounce?.cancel();
    _searchText.clear();
    _filter(() {
      _period = _Period.interval;
      _account = null;
      _categories = {};
      _min = _max = null;
      _fixed = null;
    });
  }

  List<Widget> _chips() {
    final currency = state.settings.currency;
    final range = _range;
    String? amount;
    if (_min != null && _max != null) {
      amount = "${formatMoney(_min!, currency)} \u2013 ${formatMoney(_max!, currency)}";
    } else if (_min != null) {
      amount = "\u2265 ${formatMoney(_min!, currency)}";
    } else if (_max != null) {
      amount = "\u2264 ${formatMoney(_max!, currency)}";
    }
    return [
      _FilterChip(
        icon: Icons.calendar_month_rounded, label: I18n.translate("planPeriod"), value: range == null ? null : intervalLabel(range.start, range.end),
        onTap: _pickPeriod, onClear: () => _filter(() => _period = _Period.all),
      ),
      _FilterChip(
        label: I18n.translate("planCategory"),
        value: _categories.isEmpty ? null : _categories.length == 1 ? _look(_categories.first).name : "${_look(_categories.first).name} +${_categories.length - 1}",
        onTap: _pickCategories, onClear: () => _filter(() => _categories = {}),
      ),
      if (state.bankAccounts.length > 1)
        _FilterChip(
          label: I18n.translate("filterBankAccount"), value: _accountFilter == "*" ? null : _accountName(int.parse(_accountFilter)),
          onTap: _pickAccount, onClear: () => _filter(() => _account = "*"),
        ),
      _FilterChip(label: I18n.translate("moneyAmount"), value: amount, onTap: _pickAmount, onClear: () => _filter(() => _min = _max = null)),
      _FilterChip(
        label: I18n.translate("bookingKind"), value: _fixed == null ? null : I18n.translate(_fixed! ? "fixedCost" : "manualOnly"),
        onTap: _pickKind, onClear: () => _filter(() => _fixed = null),
      ),
    ];
  }

  // ── View ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    context.watch<BudgetState>();
    final wide = context.isWide;
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(title: I18n.translate("navBookings"), actions: _headerActions(wide)),
        if (wide)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 4),
            child: Wrap(spacing: 8, runSpacing: 8, children: [SizedBox(width: 290, child: _searchField()), ..._chips()]),
          )
        else ...[
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 4), child: _searchField()),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(spacing: 8, children: _chips()),
          ),
        ],
        if (_summary.count > 0) _SummaryLine(summary: _summary, currency: state.settings.currency),
        Expanded(child: _list(wide)),
      ],
    );
    if (!context.hasDetailPane) return main;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: main),
        Container(
          width: 320,
          decoration: BoxDecoration(color: context.pb.surface, border: BorderDirectional(start: BorderSide(color: context.pb.line))),
          child: _selected == null
            ? EmptyHint(icon: Icons.edit_note_rounded, text: I18n.translate("selectBooking"))
            : BookingEditor(
                key: ValueKey(_selected!.id),
                expense: _selected!,
                onDirty: (dirty) => _dirty = dirty,
                onDelete: _delete,
                onCreateRule: _createRule,
              ),
        ),
      ],
    );
  }

  List<Widget> _headerActions(bool wide) {
    final actions = {
      "importCsv": (Icons.upload_file_rounded, () => _push(const BankImportPage())),
      "rules": (Icons.rule_rounded, () => _push(const RulesPage())),
    };
    if (wide) {
      return [
        for (final action in actions.entries)
          IconButton(icon: Icon(action.value.$1, color: context.pb.mute), tooltip: I18n.translate(action.key), constraints: const BoxConstraints(minWidth: 44, minHeight: 44), onPressed: action.value.$2),
      ];
    }
    return [
      PopupMenuButton<VoidCallback>(
        icon: Icon(Icons.more_vert_rounded, color: context.pb.mute),
        tooltip: I18n.translate("moreActions"),
        onSelected: (action) => action(),
        itemBuilder: (_) => [for (final action in actions.entries) _menuItem(action.value.$1, action.key, action.value.$2)],
      ),
    ];
  }

  Widget _searchField() => TextField(
    controller: _searchText,
    focusNode: _searchFocus,
    onChanged: _onSearchChanged,
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      fillColor: context.pb.surface,
      hintText: I18n.translate("searchBookings"),
      hintMaxLines: 1,
      isDense: true,
      prefixIcon: Icon(Icons.search_rounded, size: 21, color: context.pb.mute),
      suffixIcon: _searchText.text.isEmpty ? null : IconButton(
        icon: const Icon(Icons.close_rounded, size: 20),
        tooltip: I18n.translate("removeFilter", placeholders: {"name": I18n.translate("search")}),
        onPressed: () {
          _debounce?.cancel();
          _filter(_searchText.clear);
        },
      ),
    ),
  );

  Widget _list(bool wide) {
    if (!_loaded) return const SizedBox.shrink();
    if (_rows.isEmpty) return _empty();

    final items = _items;
    final now = DateTime.now();
    final currency = state.settings.currency;
    final manyAccounts = state.bankAccounts.length > 1;

    return Scrollbar(
      controller: _scroll,
      child: ListView.builder(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(wide ? 22 : 12, 0, wide ? 22 : 12, MediaQuery.paddingOf(context).bottom + 12),
        itemCount: items.length + (_complete ? 0 : 1),
        itemBuilder: (context, index) {
          if (index == items.length) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
          final item = items[index];
          if (item is String) {
            return _DayHeader(label: dayLabel(DateTime.parse(item), relative: true), total: formatMoney(_summary.days[item] ?? 0, currency));
          }
          final expense = item as Expense;
          final row = _BookingRow(
            expense: expense,
            look: _look(expense.categoryId),
            account: manyAccounts ? _accountName(expense.accountId) : null,
            currency: currency,
            planned: expense.date.isAfter(now),
            selected: context.hasDetailPane && expense.id == _selected?.id,
            wide: wide,
            first: items[index - 1] is String,
            last: index + 1 >= items.length || items[index + 1] is String,
            onTap: () => _open(expense),
            onMenu: (position) => _showMenu(expense, position),
          );
          if (wide) return KeyedSubtree(key: ValueKey(expense.id), child: row);
          return Dismissible(
            key: ValueKey(expense.id),
            direction: DismissDirection.endToStart,
            background: Container(
              alignment: AlignmentDirectional.centerEnd,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              color: Theme.of(context).colorScheme.error,
              child: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.onError, semanticLabel: I18n.translate("delete")),
            ),
            onDismissed: (_) => _delete(expense),
            child: row,
          );
        },
      ),
    );
  }

  Widget _empty() {
    Widget button(String key, VoidCallback action) => OutlinedButton(onPressed: action, child: Text(I18n.translate(key), textAlign: TextAlign.center));
    final Widget hint;
    if (_searchText.text.trim().isNotEmpty && _period != _Period.all) {
      hint = EmptyHint(icon: Icons.search_off_rounded, text: I18n.translate("noMatches"), action: button("searchAllTime", () => _filter(() => _period = _Period.all)));
    } else if (_hasFilter) {
      hint = EmptyHint(icon: Icons.search_off_rounded, text: I18n.translate("noMatches"), action: button("resetFilters", _resetFilters));
    } else {
      hint = EmptyHint(
        icon: Icons.receipt_long_rounded,
        text: I18n.translate("noExpenses"),
        action: FilledButton.icon(onPressed: () => showQuickAdd(context), icon: const Icon(Icons.add_rounded), label: Text(I18n.translate("newExpense"))),
      );
    }
    return SingleChildScrollView(padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom), child: hint);
  }
}

String _title(Expense expense) => expense.description.trim().isEmpty ? I18n.translate("expense") : expense.description;

PopupMenuItem<VoidCallback> _menuItem(IconData icon, String key, VoidCallback action) => PopupMenuItem(
  value: action,
  child: Row(spacing: 12, children: [Icon(icon, size: 20), Flexible(child: Text(I18n.translate(key)))]),
);

// ── Parts of the list ────────────────────────────────────────────────────────

class _SummaryLine extends StatelessWidget {
  final ExpenseSummary summary;
  final String currency;

  const _SummaryLine({required this.summary, required this.currency});

  @override
  Widget build(BuildContext context) {
    final mute = context.pb.mute;
    final planned = summary.planned.abs() < .005 ? "" : " \u00B7 ${I18n.translate("plannedPart", placeholders: {"value": formatMoney(summary.planned, currency)})}";
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.isWide ? 34 : 26, vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text("${bookingsCount(summary.count)}$planned", style: TextStyle(fontSize: 13, color: mute))),
          const SizedBox(width: 12),
          Text(formatMoney(summary.sum, currency), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, fontFeatures: tabular)),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  final String label;
  final String total;

  const _DayHeader({required this.label, required this.total});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.pb.mute, fontFeatures: tabular);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 14, 14, 6),
      child: Row(children: [Expanded(child: Semantics(header: true, child: Text(label, style: style))), Text(total, style: style)]),
    );
  }
}

class _BookingRow extends StatelessWidget {
  final Expense expense;
  final _CategoryLook look;
  final String? account;
  final String currency;
  final bool planned;
  final bool selected;
  final bool wide;
  final bool first;
  final bool last;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  const _BookingRow({required this.expense, required this.look, required this.account, required this.currency, required this.planned, required this.selected, required this.wide, required this.first, required this.last, required this.onTap, required this.onMenu});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final mute = TextStyle(fontSize: 13, color: c.mute);
    final columns = wide && MediaQuery.textScalerOf(context).scale(10) < 13;
    final amount = Text(formatMoney(expense.amount, currency), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: tabular, color: expense.repeated ? c.mute : null));
    final (icon, text, color) = expense.repeated ? (Icons.swap_horiz_rounded, "notCounted", c.mute) : (Icons.schedule_rounded, "planned", c.accent);
    final Widget? badge = !planned && !expense.repeated ? null : Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 14, color: color),
        Flexible(child: Text(I18n.translate(text), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color))),
      ],
    );
    final title = Row(
      children: [
        Flexible(child: Text(_title(expense), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: columns ? 14.5 : 16, fontWeight: FontWeight.w500))),
        if (expense.auto) Padding(
          padding: const EdgeInsetsDirectional.only(start: 6),
          child: Tooltip(message: I18n.translate("fixedCost"), child: Icon(Icons.event_repeat_rounded, size: 16, color: c.mute)),
        ),
        if (columns && badge != null) ...[const SizedBox(width: 10), Flexible(child: badge)],
      ],
    );

    final content = columns
      ? Row(
          children: [
            CategoryTile(color: look.color, icon: look.icon, size: 30),
            const SizedBox(width: 12),
            Expanded(flex: 13, child: title),
            const SizedBox(width: 12),
            Expanded(flex: 10, child: Text(look.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: mute)),
            if (account != null) ...[const SizedBox(width: 12), Expanded(flex: 10, child: Text(account!, maxLines: 1, overflow: TextOverflow.ellipsis, style: mute))],
            const SizedBox(width: 12),
            ConstrainedBox(constraints: const BoxConstraints(minWidth: 80), child: Align(alignment: AlignmentDirectional.centerEnd, widthFactor: 1, child: amount)),
          ],
        )
      : Row(
          children: [
            CategoryTile(color: look.color, icon: look.icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  title,
                  Text([look.name, ?account].join(" \u00B7 "), maxLines: 1, overflow: TextOverflow.ellipsis, style: mute),
                  ?badge,
                ],
              ),
            ),
            const SizedBox(width: 8),
            amount,
          ],
        );

    const radius = Radius.circular(18);
    final shape = columns ? BorderRadius.circular(9) : BorderRadius.vertical(top: first ? radius : Radius.zero, bottom: last ? radius : Radius.zero);
    return Padding(
      padding: EdgeInsets.only(bottom: columns ? 3 : 0),
      child: Material(
        color: selected ? c.soft : c.surface,
        borderRadius: shape,
        child: Semantics(
          selected: selected,
          button: true,
          child: GestureDetector(
            onSecondaryTapUp: (details) => onMenu(details.globalPosition),
            onLongPressStart: (details) => onMenu(details.globalPosition),
            child: InkWell(
              borderRadius: shape,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(padding: EdgeInsets.symmetric(horizontal: columns ? 12 : 14, vertical: columns ? 6 : 10), child: content),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows its [value] once it is set, then with a button that removes it.
class _FilterChip extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? value;
  final VoidCallback onTap;
  final VoidCallback onClear;

  const _FilterChip({this.icon, required this.label, required this.value, required this.onTap, required this.onClear});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final active = value != null;
    final color = active ? c.onSoft : c.ink;
    return Material(
      color: active ? c.soft : c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: active ? BorderSide.none : BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              label: active ? label : null,
              child: InkWell(
                onTap: onTap,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44, maxWidth: 220),
                  padding: EdgeInsetsDirectional.only(start: 13, end: active ? 2 : 13),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[Icon(icon, size: 18, color: color), const SizedBox(width: 6)],
                      Flexible(child: Text(value ?? label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: active ? FontWeight.w600 : FontWeight.w500, color: color))),
                    ],
                  ),
                ),
              ),
            ),
            if (active) IconButton(
              onPressed: onClear,
              icon: Icon(Icons.close_rounded, size: 18, color: color),
              tooltip: I18n.translate("removeFilter", placeholders: {"name": label}),
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Sheets ───────────────────────────────────────────────────────────────────

/// One choice out of [items], returns its key.
Future<T?> showChoiceSheet<T>(BuildContext context, {required String title, required Map<T, String> items, T? selected}) => showPBSheet<T>(context, (context) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    SheetTitle(title),
    Flexible(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.only(bottom: 12 + MediaQuery.paddingOf(context).bottom),
        children: [
          for (final item in items.entries)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: Text(item.value),
              selected: item.key == selected,
              trailing: item.key == selected ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.of(context).pop(item.key),
            ),
        ],
      ),
    ),
  ],
));

class _SheetApply extends StatelessWidget {
  final VoidCallback onPressed;

  const _SheetApply({required this.onPressed});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + MediaQuery.paddingOf(context).bottom),
    child: SizedBox(width: double.infinity, child: FilledButton(onPressed: onPressed, child: Text(I18n.translate("applyFilter")))),
  );
}

class _CategoryFilterSheet extends StatefulWidget {
  final Map<int, _CategoryLook> looks;
  final Set<int> selected;

  const _CategoryFilterSheet({required this.looks, required this.selected});

  @override
  State<_CategoryFilterSheet> createState() => _CategoryFilterSheetState();
}

class _CategoryFilterSheetState extends State<_CategoryFilterSheet> {
  late final Set<int> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SheetTitle(I18n.translate("categories")),
      Flexible(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final MapEntry(key: id, value: look) in widget.looks.entries)
              CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                secondary: CategoryTile(color: look.color, icon: look.icon, size: 36),
                title: Text(look.name),
                value: _selected.contains(id),
                onChanged: (on) => setState(() => on! ? _selected.add(id) : _selected.remove(id)),
              ),
          ],
        ),
      ),
      _SheetApply(onPressed: () => Navigator.of(context).pop(_selected)),
    ],
  );
}

class _AmountFilterSheet extends StatefulWidget {
  final double? min;
  final double? max;

  const _AmountFilterSheet({this.min, this.max});

  @override
  State<_AmountFilterSheet> createState() => _AmountFilterSheetState();
}

class _AmountFilterSheetState extends State<_AmountFilterSheet> {
  late final _min = TextEditingController(text: widget.min == null ? "" : I18n.normalizeValueString(widget.min!));
  late final _max = TextEditingController(text: widget.max == null ? "" : I18n.normalizeValueString(widget.max!));

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  void _apply() {
    var min = parseAmount(_min.text)?.abs(), max = parseAmount(_max.text)?.abs();
    if (min != null && max != null && min > max) (min, max) = (max, min);
    Navigator.of(context).pop((min, max));
  }

  Widget _field(TextEditingController controller, String key, {bool autofocus = false}) => TextField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [DecimalTextInputFormatter(decimalRange: 2)],
    decoration: InputDecoration(labelText: I18n.translate(key)),
    onChanged: (value) => applyDecimalFormatting(value, controller, setState),
    onSubmitted: (_) => _apply(),
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SheetTitle(I18n.translate("moneyAmount")),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Row(spacing: 12, children: [Expanded(child: _field(_min, "amountFrom", autofocus: true)), Expanded(child: _field(_max, "amountTo"))]),
        ),
        _SheetApply(onPressed: _apply),
      ],
    ),
  );
}

// ── Detail pane ──────────────────────────────────────────────────────────────

/// Edits one booking in place.
class BookingEditor extends StatefulWidget {
  final Expense expense;
  final ValueChanged<bool> onDirty;
  final ValueChanged<Expense> onDelete;
  final ValueChanged<Expense> onCreateRule;

  const BookingEditor({super.key, required this.expense, required this.onDirty, required this.onDelete, required this.onCreateRule});

  @override
  State<BookingEditor> createState() => _BookingEditorState();
}

class _BookingEditorState extends State<BookingEditor> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  late int _categoryId;
  late int _accountId;
  late DateTime _date;
  bool _dirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _fill();
  }

  @override
  void didUpdateWidget(BookingEditor old) {
    super.didUpdateWidget(old);
    // changed elsewhere, for example by a sync
    if (!_dirty && old.expense != widget.expense) _fill();
  }

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  void _fill() {
    final expense = widget.expense;
    _amount.text = I18n.normalizeValueString(expense.amount);
    _description.text = expense.description;
    _categoryId = expense.categoryId;
    _accountId = expense.accountId;
    _date = expense.date;
  }

  void _setDirty(bool dirty) {
    setState(() => _dirty = dirty);
    widget.onDirty(dirty);
  }

  void _change(VoidCallback change) {
    change();
    _setDirty(true);
  }

  Future<void> _pickCategory() async {
    final id = await showCategoryPicker(context, title: I18n.translate("chooseCategory"), selected: _categoryId, includePots: widget.expense.auto);
    if (id != null && id != _categoryId && mounted) _change(() => _categoryId = id);
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(1970), lastDate: DateTime(2100), locale: Locale(I18n.getLocaleString()));
    if (date != null && !DateUtils.isSameDay(date, _date) && mounted) _change(() => _date = date);
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final expense = Expense(widget.expense.toMap())
      ..amount = parseAmount(_amount.text)!
      ..description = _description.text.trim()
      ..categoryId = _categoryId
      ..accountId = _accountId
      ..date = _date;
    // the reload that follows may show the saved values
    _setDirty(false);
    await context.read<BudgetState>().saveExpense(expense);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final state = context.watch<BudgetState>();
    final category = state.categories.where((x) => x.categoryId == _categoryId).firstOrNull;
    Widget tappable(String label, String value, VoidCallback onTap) => InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: InputDecorator(decoration: InputDecoration(labelText: I18n.translate(label)), child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis)),
    );

    return Form(
      key: _form,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          Row(
            children: [
              if (category != null) CategoryTile.of(category, size: 36) else const CategoryTile(color: Colors.grey, icon: unassignedIcon, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_title(widget.expense), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    Text(I18n.translate(widget.expense.auto ? "fixedCost" : "editBooking"), style: TextStyle(fontSize: 13, color: c.mute)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            inputFormatters: [DecimalTextInputFormatter(decimalRange: 2)],
            decoration: InputDecoration(labelText: I18n.translate("moneyAmount"), suffixText: state.settings.currency),
            validator: (value) => (parseAmount(value) ?? 0) == 0 ? I18n.translate("validAmount") : null,
            onChanged: (value) => _change(() => applyDecimalFormatting(value, _amount, setState)),
            onFieldSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _description,
            decoration: InputDecoration(labelText: I18n.translate("descriptionMand")),
            onChanged: (_) => _setDirty(true),
            onFieldSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          tappable("planCategory", category?.displayName ?? I18n.translate("unassigned"), _pickCategory),
          if (state.bankAccounts.length > 1) ...[
            const SizedBox(height: 10),
            tappable("filterBankAccount", state.bankAccounts.where((a) => a.id == _accountId).firstOrNull?.name ?? "", () async {
              final id = await showChoiceSheet<int>(context, title: I18n.translate("filterBankAccount"), items: {for (final a in state.bankAccounts) a.id!: a.name}, selected: _accountId);
              if (id != null && id != _accountId && mounted) _change(() => _accountId = id);
            }),
          ],
          const SizedBox(height: 10),
          tappable("date", DateFormat.yMMMMd(I18n.getLocaleString()).format(_date), _pickDate),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(onPressed: _dirty && !_saving ? _save : null, child: Text(I18n.translate("save"))),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: c.danger),
                onPressed: _saving ? null : () => widget.onDelete(widget.expense),
                child: Text(I18n.translate("delete")),
              ),
            ],
          ),
          if (widget.expense.description.trim().isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(onPressed: () => widget.onCreateRule(widget.expense), icon: const Icon(Icons.rule_rounded, size: 18), label: Text(I18n.translate("createRuleFrom"))),
            ),
        ],
      ),
    );
  }
}
