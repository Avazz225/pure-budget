import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/database_helper.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/bankaccount.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_budget.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/screens_mobile/mobile_receipt_scanner.dart';
import 'package:jne_household_app/services/last_category.dart';
import 'package:provider/provider.dart';

/// Opens the quick entry sheet. Everything passed is preselected.
Future<void> showQuickAdd(BuildContext context, {int? categoryId, double? amount, String? description, DateTime? date}) async {
  final state = context.read<BudgetState>();
  final messenger = ScaffoldMessenger.of(context);
  final wide = context.isWide;
  final expense = await showPBSheet<Expense>(
    context,
    (_) => _QuickAddSheet(categoryId: categoryId, amount: amount, description: description, date: date),
  );
  if (expense == null) return;

  final category = state.categories.where((c) => c.categoryId == expense.categoryId).firstOrNull;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      persist: false,
      duration: const Duration(seconds: 6),
      width: wide ? 440 : null,
      content: Text(I18n.translate("expenseSaved", placeholders: {
        "category": category?.displayName ?? I18n.translate("unassigned"),
        "value": formatMoney(expense.amount, state.settings.currency),
      })),
      action: SnackBarAction(label: I18n.translate("undo"), onPressed: () => state.deleteExpense(expense)),
    ));
}

/// Opens the receipt scanner directly, does nothing where it is not available.
Future<void> scanReceipt(BuildContext context, {int? categoryId}) async {
  final state = context.read<BudgetState>();
  if (!state.proStatusIsSet(mobileOnly: true)) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReceiptPage(
    baseCurrency: state.settings.currency, budgetState: state, designState: context.read<DesignState>(),
    overrideCatId: categoryId, closeAfterSuccess: categoryId != null,
  )));
}

class _QuickAddSheet extends StatefulWidget {
  final int? categoryId;
  final double? amount;
  final String? description;
  final DateTime? date;

  const _QuickAddSheet({this.categoryId, this.amount, this.description, this.date});

  @override
  State<_QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<_QuickAddSheet> {
  static const _maxCents = 999999999;

  late final BudgetState _state = context.read<BudgetState>();
  late final _note = TextEditingController(text: widget.description);
  final _noteFocus = FocusNode();
  final _selectedKey = GlobalKey();

  int _cents = 0;
  bool _negative = false;

  /// Digits after a typed decimal separator. Null while cents fill from the
  /// right, which is what the number pad does.
  int? _decimals;

  late DateTime? _date = widget.date;
  int? _accountId;
  int? _category;

  /// The user (or the caller) chose the category, nothing may change it.
  bool _chosen = false;
  int? _lastUsed;
  late bool _showNote = widget.description?.isNotEmpty ?? false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.amount != null) {
      _cents = (widget.amount!.abs() * 100).round().clamp(0, _maxCents);
      _negative = widget.amount! < 0;
    }
    _noteFocus.addListener(() => setState(() {}));
    if (_state.bookableCategories.any((c) => c.categoryId == widget.categoryId)) {
      _category = widget.categoryId;
      _chosen = true;
      _revealCategory();
    } else {
      _suggest();
      lastUsedCategory(_state.bookableCategories.map((c) => c.categoryId)).then((id) {
        if (!mounted) return;
        setState(() {
          _lastUsed = id;
          _suggest();
        });
        _revealCategory();
      });
    }
  }

  @override
  void dispose() {
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  void _suggest() {
    if (!_chosen) _category = _state.suggestCategory(_note.text) ?? _lastUsed;
  }

  void _revealCategory() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final selected = _selectedKey.currentContext;
    if (selected != null) Scrollable.ensureVisible(selected, alignment: .5);
  });

  double get _amount => (_negative ? -_cents : _cents) / 100;
  bool get _canSave => _cents != 0 && _category != null && !_saving;

  /// The account the user picked, else the one of the category, else the filter.
  BankAccount? get _account {
    final accounts = _state.bankAccounts;
    BankAccount? find(int? id) => accounts.where((a) => a.id == id).firstOrNull;
    final category = _state.categories.where((c) => c.categoryId == _category).firstOrNull;
    return find(_accountId) ?? find(category?.overrideBankAccount) ?? find(int.tryParse(_state.settings.filterBudget)) ?? accounts.firstOrNull;
  }

  void _digit(int digit) => setState(() {
    if (_decimals == null) {
      if (_cents * 10 + digit <= _maxCents) _cents = _cents * 10 + digit;
    } else if (_decimals! < 2) {
      _cents += digit * (_decimals == 0 ? 10 : 1);
      _decimals = _decimals! + 1;
    }
  });

  /// After "23," the 23 are whole units.
  void _separator() => setState(() {
    if (_decimals != null || _cents * 100 > _maxCents) return;
    _cents *= 100;
    _decimals = 0;
  });

  void _delete() => setState(() {
    switch (_decimals) {
      case null:
        _cents ~/= 10;
      case 0:
        _decimals = null;
        _cents ~/= 100;
      case final decimals:
        _cents -= _cents % (decimals == 1 ? 100 : 10);
        _decimals = decimals - 1;
    }
  });

  void _clear() => setState(() {
    _cents = 0;
    _decimals = null;
    _negative = false;
  });

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (_noteFocus.hasFocus || keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isAltPressed) return KeyEventResult.ignored;

    final digit = int.tryParse(event.character ?? "");
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _save();
    } else if (key == LogicalKeyboardKey.backspace) {
      _delete();
    } else if (digit != null) {
      _digit(digit);
    } else if (event.character == "," || event.character == ".") {
      _separator();
    } else if (event.character == "-") {
      setState(() => _negative = !_negative);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      cancelText: I18n.translate("cancel"),
      helpText: I18n.translate("selectDate"),
      confirmText: I18n.translate("ok"),
      locale: Locale(I18n.getLocaleString()),
    );
    if (picked != null && mounted) setState(() => _date = DateUtils.isSameDay(picked, now) ? null : picked);
  }

  void _openNote() {
    setState(() => _showNote = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _noteFocus.requestFocus());
  }

  Future<void> _scan() async {
    final data = await Navigator.of(context).push<double>(MaterialPageRoute(builder: (_) => ReceiptPage(
      baseCurrency: _state.settings.currency, budgetState: _state, designState: context.read<DesignState>(), returnAmount: true,
    )));
    if (data == null || !mounted) return;
    setState(() {
      _cents = (data.abs() * 100).round().clamp(0, _maxCents);
      _negative = data < 0;
      _decimals = null;
    });
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final expense = Expense({
      "accountId": _account?.id ?? -1,
      "categoryId": _category,
      "description": _note.text.trim(),
      "date": formatForSqlite(_date ?? DateTime.now()),
      "amount": _amount,
      "auto": 0,
      "autoId": -1,
    });
    try {
      await _state.saveExpense(expense);
      if (mounted) navigator.pop(expense);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String get _dateLabel {
    final now = DateTime.now();
    final date = _date ?? now;
    if (DateUtils.isSameDay(date, now)) return I18n.translate("today");
    if (DateUtils.isSameDay(date, DateUtils.addDaysToDate(now, -1))) return I18n.translate("yesterday");
    final locale = I18n.getLocaleString();
    return (date.year == now.year ? DateFormat.MMMd(locale) : DateFormat.yMMMd(locale)).format(date);
  }

  @override
  Widget build(BuildContext context) {
    // categories may arrive with a sync while the sheet is open
    final state = context.watch<BudgetState>();
    final c = context.pb;
    final categories = state.bookableCategories;
    final account = _account;
    final typingNote = _noteFocus.hasFocus && MediaQuery.viewInsetsOf(context).bottom > 0;

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        // amount, chips, number pad and button
        final room = constraints.maxHeight - (typingNote ? 260 : 470) - (_showNote ? 64 : 0);
        final rowHeight = 66 + 17 * scale;
        final tight = room < 1.8 * rowHeight;
        final keyHeight = tight ? 46.0 : 50.0;

        return Padding(
          padding: EdgeInsets.fromLTRB(16, tight ? 14 : 20, 16, 16 + MediaQuery.paddingOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: SizedBox(
                  height: tight ? 52 : 60,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      "${_negative ? "\u2212" : ""}${formatMoney(_cents / 100, state.settings.currency)}",
                      style: TextStyle(fontSize: 52, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -1.5, fontFeatures: tabular, color: _cents == 0 ? c.mute : c.ink),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: [
                    _Chip(icon: Icons.today_rounded, label: _dateLabel, tooltip: I18n.translate("selectDate"), onTap: _pickDate),
                    if (state.bankAccounts.length > 1)
                      PopupMenuButton<int>(
                        tooltip: I18n.translate("filterBankAccount"),
                        initialValue: account?.id,
                        onSelected: (id) => setState(() => _accountId = id),
                        itemBuilder: (_) => [for (final a in state.bankAccounts) PopupMenuItem(value: a.id, child: Text(a.name))],
                        child: _Chip(icon: Icons.account_balance_wallet_outlined, label: account?.name ?? ""),
                      ),
                    if (!_showNote) _Chip(icon: Icons.edit_note_rounded, label: I18n.translate("note"), onTap: _openNote),
                    if (state.proStatusIsSet(mobileOnly: true))
                      _Chip(icon: Icons.document_scanner_outlined, tooltip: I18n.translate("receiptScanner"), onTap: _scan),
                  ]),
                ),
              ),
              if (_showNote)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextField(
                    controller: _note,
                    focusNode: _noteFocus,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(hintText: I18n.translate("note"), isDense: true),
                    onChanged: (_) => setState(_suggest),
                    onSubmitted: (_) => _canSave ? _save() : _noteFocus.unfocus(),
                  ),
                ),
              const SizedBox(height: 12),
              Flexible(child: _Categories(
                categories: categories, selected: _category, selectedKey: _selectedKey, singleRow: tight, rowHeight: rowHeight,
                onSelect: (id) => setState(() {
                  _category = id;
                  _chosen = true;
                }),
              )),
              const SizedBox(height: 12),
              if (!typingNote) ...[
                _NumberPad(keyHeight: keyHeight, onDigit: _digit, onDelete: _delete, onClear: _clear, onSign: () => setState(() => _negative = !_negative)),
                const SizedBox(height: 12),
              ],
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: Size.fromHeight(tight ? 48 : 54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)), textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                onPressed: _canSave ? _save : null,
                child: Text(I18n.translate("save")),
              ),
            ],
          ),
        );
      }),
    );
  }
}

class _Chip extends StatelessWidget {
  final IconData icon;
  final String? label;
  final String? tooltip;
  final VoidCallback? onTap;

  const _Chip({required this.icon, this.label, this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
          Icon(icon, size: 19, color: c.ink),
          if (label != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 170),
              child: Text(label!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            ),
        ]),
      ),
    );
    final chip = Material(
      color: c.bg,
      borderRadius: BorderRadius.circular(12),
      child: onTap == null ? content : InkWell(borderRadius: BorderRadius.circular(12), onTap: onTap, child: content),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }
}

class _Categories extends StatelessWidget {
  final List<CategoryBudget> categories;
  final int? selected;
  final Key selectedKey;

  /// One row that scrolls sideways, for small screens.
  final bool singleRow;
  final double rowHeight;
  final ValueChanged<int> onSelect;

  const _Categories({required this.categories, required this.selected, required this.selectedKey, required this.singleRow, required this.rowHeight, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final columns = (constraints.maxWidth / (72 * (scale > 1 ? scale : 1) + 12)).floor().clamp(2, 6);
      final width = (constraints.maxWidth - 4 * (columns - 1)) / columns - .01;
      final tiles = [
        for (final category in categories)
          SizedBox(
            key: category.categoryId == selected ? selectedKey : null,
            width: width,
            child: _CategoryPick(category: category, selected: category.categoryId == selected, onTap: () => onSelect(category.categoryId)),
          ),
      ];
      if (singleRow) return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(spacing: 4, children: tiles));
      return ConstrainedBox(
        // a cut row shows that there is more
        constraints: BoxConstraints(maxHeight: rowHeight * 3.4),
        child: SingleChildScrollView(child: Wrap(spacing: 4, runSpacing: 4, children: tiles)),
      );
    });
  }
}

class _CategoryPick extends StatelessWidget {
  final CategoryBudget category;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryPick({required this.category, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? c.soft : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: LayoutBuilder(builder: (context, constraints) => Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                CategoryTile.of(category, size: 44),
                // slightly long names shrink, very long ones are cut
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth * 1.3),
                    child: Text(category.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.6, letterSpacing: -.1, color: selected ? c.onSoft : c.ink, fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
                  ),
                ),
              ],
            )),
          ),
        ),
      ),
    );
  }
}

class _NumberPad extends StatelessWidget {
  final double keyHeight;
  final ValueChanged<int> onDigit;
  final VoidCallback onDelete;
  final VoidCallback onClear;
  final VoidCallback onSign;

  const _NumberPad({required this.keyHeight, required this.onDigit, required this.onDelete, required this.onClear, required this.onSign});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    Widget key(Widget child, VoidCallback onTap, {String? label, VoidCallback? onLongPress}) => Expanded(
      child: Semantics(
        label: label,
        button: true,
        child: Material(
          color: c.bg,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            // keeps the hardware keyboard on the amount
            canRequestFocus: false,
            borderRadius: BorderRadius.circular(14),
            highlightColor: c.soft,
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(height: keyHeight, child: Center(child: child)),
          ),
        ),
      ),
    );
    Widget text(String text) => Text(text, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w500));
    Widget digit(int d) => key(text("$d"), () => onDigit(d));

    return Column(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
      for (final row in const [[1, 2, 3], [4, 5, 6], [7, 8, 9]]) Row(spacing: 6, children: [for (final d in row) digit(d)]),
      Row(spacing: 6, children: [
        key(ExcludeSemantics(child: text("±")), onSign, label: I18n.translate("changeSign")),
        digit(0),
        key(const Icon(Icons.backspace_outlined, size: 24), onDelete, label: I18n.translate("deleteDigit"), onLongPress: onClear),
      ]),
    ]);
  }
}
