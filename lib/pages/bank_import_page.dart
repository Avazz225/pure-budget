import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/expense.dart';
import 'package:jne_household_app/pages/bookings_page.dart';
import 'package:jne_household_app/services/bank_import.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/move_dialog.dart';
import 'package:provider/provider.dart';

typedef PickedFile = ({String name, Uint8List bytes});

/// Lets the user pick a file, null if nothing was chosen.
Future<PickedFile?> pickBankFile() async {
  // no filter: Android does not know the type of many .csv files
  final file = await FilePicker.pickFile();
  if (file?.path == null) return null;
  final source = File(file!.path!);
  if (await source.length() > 50 * 1024 * 1024) throw const FileSystemException("Too large for a statement");
  final bytes = await source.readAsBytes();
  // Phones hand over a copy, which must not stay behind. Only this one: the
  // custom background is stored in the same folder.
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      await source.delete();
    } on FileSystemException {
      // the system empties that folder itself
    }
  }
  return (name: file.name, bytes: bytes);
}

/// Bookings of a file, by what the user has to decide about them.
enum _Group {
  fresh("importNew"),
  duplicates("importDuplicates"),
  income("importIncome");

  const _Group(this.labelKey);
  final String labelKey;

  static _Group of(BankRow row) => row.duplicateOf != null ? duplicates : row.income ? income : fresh;
}

/// Reads a CSV file of a bank and books what the user selects. Everything
/// happens on this device.
class BankImportPage extends StatefulWidget {
  final Future<PickedFile?> Function() pickFile;

  const BankImportPage({super.key, this.pickFile = pickBankFile});

  @override
  State<BankImportPage> createState() => _BankImportPageState();
}

class _BankImportPageState extends State<BankImportPage> {
  List<ImportBatch> _batches = [];
  PickedFile? _file;
  KnownData? _known;
  BankAnalysis? _analysis;
  Map<_Group, List<BankRow>> _groups = {};
  _Group _group = _Group.fresh;
  int _accountId = -1;
  int _selectedCount = 0;
  double _selectedSum = 0;

  /// The file is being read, or undone.
  bool _busy = false;

  /// 0 to 1 while bookings are written.
  double? _progress;

  BudgetState get _state => context.read<BudgetState>();

  @override
  void initState() {
    super.initState();
    _loadBatches();
  }

  Future<void> _loadBatches() async {
    final batches = await BankImport().batches();
    if (mounted) setState(() => _batches = batches);
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final file = await widget.pickFile();
      if (file == null || !mounted) return;
      final state = _state;
      _known = await KnownData.load(state);
      _file = file;
      final accounts = state.bankAccounts.map((a) => a.id!);
      final preferred = [int.tryParse(state.settings.filterBudget), _batches.firstOrNull?.accountId, -1];
      _accountId = preferred.whereType<int>().where(accounts.contains).firstOrNull ?? accounts.first;
      await _analyze(null);
    } catch (e) {
      Logger().warning("Statement not readable: ${e.runtimeType}", tag: "bankImport");
      _file = null;
      if (mounted) context.showSnackBar("importFileError");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _analyze(ColumnMapping? mapping) async {
    final analysis = await analyzeBankFile(_file!.bytes, _known!, mapping: mapping, monthFirst: I18n.language == "en");
    if (!mounted) return;
    setState(() {
      _analysis = analysis;
      _groups = {for (final group in _Group.values) group: []};
      for (final row in analysis.rows) {
        _groups[_Group.of(row)]!.add(row);
      }
      _group = _Group.values.where((g) => _groups[g]!.isNotEmpty).firstOrNull ?? _Group.fresh;
      _sum();
    });
  }

  void _sum() {
    _selectedCount = 0;
    _selectedSum = 0;
    for (final row in _analysis!.rows) {
      if (!row.selected) continue;
      _selectedCount++;
      _selectedSum += row.amount;
    }
  }

  void _closeFile() => setState(() {
    _file = null;
    _analysis = null;
    _known = null;
    _groups = {};
  });

  Future<void> _editColumns() async {
    final mapping = await showPBSheet<ColumnMapping>(context, (_) => _ColumnSheet(analysis: _analysis!));
    if (mapping == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _analyze(mapping);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAccount() async {
    final id = await showChoiceSheet<int>(context, title: I18n.translate("filterBankAccount"), items: {for (final a in _state.bankAccounts) a.id!: a.name}, selected: _accountId);
    if (id != null && mounted) setState(() => _accountId = id);
  }

  Future<void> _pickCategory(BankRow row) async {
    final messenger = ScaffoldMessenger.of(context);
    final id = await showCategoryPicker(context, title: I18n.translate("chooseCategory"), selected: row.categoryId);
    if (id == null || !mounted) return;
    void assign(BankRow row) {
      row.categoryId = id;
      row.suggestedBy = SuggestedBy.none;
    }
    setState(() => assign(row));
    messenger.hideCurrentSnackBar();
    // imports put the payee in front, the rest differs every time
    String payee(BankRow row) => row.description.split(",").first.toLowerCase();
    final same = _analysis!.rows.where((r) => r != row && r.categoryId != id && payee(r) == payee(row)).toList();
    if (same.isEmpty || payee(row).isEmpty) return;
    messenger.showSnackBar(SnackBar(
      persist: false,
      duration: const Duration(seconds: 6),
      content: Text(row.description.split(",").first, maxLines: 1, overflow: TextOverflow.ellipsis),
      action: SnackBarAction(
        label: I18n.translate("applyToSame", placeholders: {"count": "${same.length}"}),
        onPressed: () {
          if (mounted) setState(() => same.forEach(assign));
        },
      ),
    ));
  }

  Future<void> _import() async {
    final rows = _analysis!.rows.where((row) => row.selected).toList();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _progress = 0);
    try {
      await BankImport().run(_state, rows, accountId: _accountId, name: _file!.name, onProgress: (value) {
        if (mounted) setState(() => _progress = value);
      });
      if (!mounted) return;
      context.showSnackBar("importDone", placeholders: {"count": NumberFormat.decimalPattern(I18n.comma() ? "de" : "en").format(rows.length)});
      _closeFile();
    } catch (e) {
      Logger().error("Import failed: $e", tag: "bankImport");
      if (mounted) context.showSnackBar("importNotSaved");
    } finally {
      if (mounted) setState(() => _progress = null);
    }
    await _loadBatches();
  }

  Future<void> _undo(ImportBatch batch) async {
    final content = await BankImport().content(batch);
    if (!mounted) return;
    final delete = await showDialog<List<Expense>>(
      context: context,
      builder: (_) => _UndoDialog(batch: batch, untouched: content.untouched, changed: content.changed, currency: _state.settings.currency),
    );
    if (delete == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await BankImport().undo(_state, batch, delete);
      if (mounted) context.showSnackBar("undoImportDone");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _loadBatches();
  }

  // ── View ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    context.watch<BudgetState>();
    final preview = _analysis != null;
    final Widget body;
    if (_progress != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: LinearProgressIndicator(value: _progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
        ),
      );
    } else if (_busy) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = preview ? _preview() : _start();
    }
    return PopScope(
      canPop: !preview && _progress == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _progress == null) _closeFile();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(I18n.translate("importCsv"))),
        body: SafeArea(
          child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 820), child: body)),
        ),
      ),
    );
  }

  Widget _start() => ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: [
      EmptyHint(
        icon: Icons.upload_file_rounded,
        text: I18n.translate("importIntro"),
        action: FilledButton.icon(onPressed: _pick, icon: const Icon(Icons.folder_open_rounded, size: 20), label: Text(I18n.translate("pickFile"))),
      ),
      if (_batches.isNotEmpty) ...[
        SectionTitle(I18n.translate("pastImports")),
        PBCard(
          child: Column(children: [
            for (final batch in _batches)
              ListTile(
                contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 6),
                title: Text(batch.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [bookingsCount(batch.count), dayLabel(batch.date), ?_state.bankAccounts.where((a) => a.id == batch.accountId).firstOrNull?.name].join(" \u00B7 "),
                  style: TextStyle(fontSize: 13, color: context.pb.mute),
                ),
                trailing: IconButton(icon: const Icon(Icons.undo_rounded), tooltip: I18n.translate("undoImport"), onPressed: () => _undo(batch)),
              ),
          ]),
        ),
      ],
    ],
  );

  Widget _preview() {
    final analysis = _analysis!;
    final c = context.pb;
    final mute = TextStyle(fontSize: 13, color: c.mute);
    final rows = _groups[_group]!;
    final info = switch (_group) { _Group.duplicates => "importDuplicatesInfo", _Group.income => "importIncomeInfo", _Group.fresh => null };
    final account = _state.bankAccounts.where((a) => a.id == _accountId).firstOrNull;
    final picked = rows.where((r) => r.selected).length;

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverList.list(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    [_file!.name, if (analysis.unreadable > 0) I18n.translate("importSkipped", placeholders: {"count": "${analysis.unreadable}"})].join(" \u00B7 "),
                    style: mute,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (_state.bankAccounts.length > 1)
                        OutlinedButton.icon(onPressed: _pickAccount, icon: const Icon(Icons.account_balance_wallet_outlined, size: 18), label: Text(account?.name ?? "")),
                      OutlinedButton.icon(onPressed: _editColumns, icon: const Icon(Icons.view_column_outlined, size: 18), label: Text(I18n.translate("importColumns"))),
                    ],
                  ),
                ),
                if (analysis.rows.isEmpty)
                  EmptyHint(icon: Icons.search_off_rounded, text: I18n.translate("importUnreadable"))
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final group in _Group.values)
                          if (_groups[group]!.isNotEmpty) ChoiceChip(
                            label: Text("${I18n.translate(group.labelKey)} (${_groups[group]!.length})"),
                            selected: group == _group,
                            showCheckmark: false,
                            onSelected: (_) => setState(() => _group = group),
                          ),
                      ],
                    ),
                  ),
                  if (info != null) Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 4), child: Text(I18n.translate(info), style: mute)),
                  CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    title: Text(I18n.translate("selectAll"), style: const TextStyle(fontSize: 14)),
                    tristate: true,
                    value: picked == 0 ? false : picked == rows.length ? true : null,
                    onChanged: (_) => setState(() {
                      final all = picked < rows.length;
                      for (final row in rows) {
                        row.selected = all;
                      }
                      _sum();
                    }),
                  ),
                ],
              ]),
              SliverList.builder(itemCount: rows.length, itemBuilder: (context, index) => _row(rows[index])),
              const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
            ],
          ),
        ),
        if (analysis.rows.isNotEmpty) Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: FilledButton(
            onPressed: _selectedCount == 0 ? null : _import,
            child: Text(
              "${I18n.translate("importAction", placeholders: {"count": "$_selectedCount"})} \u00B7 ${formatMoney(_selectedSum, _state.settings.currency)}",
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(BankRow row) {
    final c = context.pb;
    final mute = TextStyle(fontSize: 13, color: c.mute);
    final category = _state.bookableCategories.where((x) => x.categoryId == row.categoryId).firstOrNull;
    final (hintIcon, hintKey) = switch (row.suggestedBy) {
      SuggestedBy.rule => (Icons.rule_rounded, "suggestedByRule"),
      SuggestedBy.learned => (Icons.history_rounded, "suggestedByHistory"),
      SuggestedBy.none => (null, ""),
    };
    void toggle() => setState(() {
      row.selected = !row.selected;
      _sum();
    });
    return Material(
      color: c.surface,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 14, 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(value: row.selected, onChanged: (_) => toggle(), semanticLabel: row.description),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: toggle,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(row.description.isEmpty ? I18n.translate("expense") : row.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                                Text([dayLabel(row.date), if (row.pending) I18n.translate("importPending")].join(" \u00B7 "), style: mute),
                                if (row.duplicateOf != null)
                                  Text(I18n.translate("duplicateOf", placeholders: {"name": row.duplicateOf!.isEmpty ? I18n.translate("expense") : row.duplicateOf!}), maxLines: 2, overflow: TextOverflow.ellipsis, style: mute),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(formatMoney(row.amount, _state.settings.currency), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: tabular)),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _pickCategory(row),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          if (category != null) CategoryTile.of(category, size: 26),
                          Flexible(child: Text(category?.displayName ?? I18n.translate("unassigned"), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: row.categoryId == -1 ? c.mute : c.ink))),
                          if (hintIcon != null) Tooltip(message: I18n.translate(hintKey), child: Icon(hintIcon, size: 16, color: c.mute)),
                          Icon(Icons.expand_more_rounded, size: 18, color: c.mute),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Columns ──────────────────────────────────────────────────────────────────

class _ColumnSheet extends StatefulWidget {
  final BankAnalysis analysis;

  const _ColumnSheet({required this.analysis});

  @override
  State<_ColumnSheet> createState() => _ColumnSheetState();
}

class _ColumnSheetState extends State<_ColumnSheet> {
  late final ColumnMapping _mapping = widget.analysis.mapping.copy();

  /// Title of the column with its first value, titles alone are often cryptic.
  String _label(int column) {
    final title = widget.analysis.titles[column];
    final example = widget.analysis.sample.map((row) => column < row.length ? row[column] : "").where((c) => c.isNotEmpty).firstOrNull;
    final name = title.isEmpty ? I18n.translate("colNumber", placeholders: {"index": "${column + 1}"}) : title;
    return example == null ? name : "$name ($example)";
  }

  Widget _column(String labelKey, int? value, ValueChanged<int?> onChanged) => InputDecorator(
    decoration: InputDecoration(labelText: I18n.translate(labelKey)),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<int?>(
        value: value,
        isExpanded: true,
        isDense: true,
        items: [
          DropdownMenuItem(value: null, child: Text(I18n.translate("colNone"))),
          for (int i = 0; i < widget.analysis.titles.length; i++)
            DropdownMenuItem(value: i, child: Text(_label(i), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (column) => setState(() => onChanged(column)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SheetTitle(I18n.translate("importColumns")),
      Flexible(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          children: [
            Column(spacing: 12, children: [
              _column("date", _mapping.date, (v) => _mapping.date = v),
              _column("colPayee", _mapping.payee, (v) => _mapping.payee = v),
              _column("colPurpose", _mapping.purpose, (v) => _mapping.purpose = v),
              _column("moneyAmount", _mapping.amount, (v) => _mapping.amount = v),
              if (_mapping.amount == null) ...[
                _column("colDebit", _mapping.debit, (v) => _mapping.debit = v),
                _column("colCredit", _mapping.credit, (v) => _mapping.credit = v),
              ] else
                _column("colDirection", _mapping.direction, (v) => _mapping.direction = v),
            ]),
            if (_mapping.amount != null && _mapping.direction == null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(I18n.translate("positiveIsExpense"), style: const TextStyle(fontSize: 15)),
                value: _mapping.positiveIsExpense,
                onChanged: (v) => setState(() => _mapping.positiveIsExpense = v),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(I18n.translate("monthFirst"), style: const TextStyle(fontSize: 15)),
              value: _mapping.monthFirst,
              onChanged: (v) => setState(() => _mapping.monthFirst = v),
            ),
          ],
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.paddingOf(context).bottom),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(onPressed: _mapping.complete ? () => Navigator.of(context).pop(_mapping) : null, child: Text(I18n.translate("applyFilter"))),
        ),
      ),
    ],
  );
}

// ── Undo ─────────────────────────────────────────────────────────────────────

/// Returns the bookings to delete, null if the user stepped back.
class _UndoDialog extends StatefulWidget {
  final ImportBatch batch;
  final List<Expense> untouched;
  final List<Expense> changed;
  final String currency;

  const _UndoDialog({required this.batch, required this.untouched, required this.changed, required this.currency});

  @override
  State<_UndoDialog> createState() => _UndoDialogState();
}

class _UndoDialogState extends State<_UndoDialog> {
  bool _withChanged = false;

  @override
  Widget build(BuildContext context) {
    final changed = widget.changed;
    return AdaptiveAlertDialog(
      title: Text(I18n.translate("undoImport")),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(I18n.translate("undoImportText", placeholders: {"count": NumberFormat.decimalPattern(I18n.comma() ? "de" : "en").format(widget.untouched.length), "name": widget.batch.name})),
            if (changed.isNotEmpty) ...[
              Text(I18n.translate("undoImportChanged", placeholders: {"count": "${changed.length}"}), style: const TextStyle(fontWeight: FontWeight.w600)),
              for (final expense in changed.take(5))
                Text("${dayLabel(expense.date)} \u00B7 ${expense.description} \u00B7 ${formatMoney(expense.amount, widget.currency)}", maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: context.pb.mute)),
              if (changed.length > 5) Text("+ ${changed.length - 5}", style: TextStyle(fontSize: 13, color: context.pb.mute)),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(I18n.translate("undoImportChangedDelete"), style: const TextStyle(fontSize: 15)),
                value: _withChanged,
                onChanged: (value) => setState(() => _withChanged = value!),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(I18n.translate("cancel"))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error, foregroundColor: Theme.of(context).colorScheme.onError),
          onPressed: () => Navigator.of(context).pop([...widget.untouched, if (_withChanged) ...changed]),
          child: Text(I18n.translate("delete")),
        ),
      ],
    );
  }
}
