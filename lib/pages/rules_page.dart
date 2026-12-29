import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/category_rule.dart';
import 'package:jne_household_app/screens_mobile/mobile_in_app_purchase.dart';
import 'package:jne_household_app/services/category_rules.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/dialogs/move_dialog.dart';
import 'package:provider/provider.dart';

/// Opens the editor with a rule made from a booking.
Future<void> createRuleFrom(BuildContext context, {required String description, required int categoryId}) async {
  final state = context.read<BudgetState>();
  if (!state.proStatusIsSet(simplePro: true)) {
    context.showSnackBar("rulesPro");
    return;
  }
  // imports put the payee in front, the rest differs every time
  await _editRule(context, CategoryRule(pattern: description.split(",").first.trim(), categoryId: categoryId, position: state.categoryRules.length));
}

Future<void> _editRule(BuildContext context, CategoryRule rule) async {
  final usage = await RuleUsage.load();
  if (context.mounted) await showPBSheet<void>(context, (_) => _RuleEditor(rule: rule, usage: usage));
}

class RulesPage extends StatefulWidget {
  /// Replaces the check of the purchase, which is always positive in debug mode.
  @visibleForTesting
  final bool? pro;

  const RulesPage({super.key, this.pro});

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  BudgetState? _state;

  /// Rule id -> bookings it matches.
  Map<int?, int> _matches = {};

  /// Bookings without a category that a rule would file.
  int _open = 0;

  /// Order while a drag is being saved.
  List<CategoryRule>? _dragged;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = context.read<BudgetState>();
    if (state == _state) return;
    _state?.removeListener(_load);
    _state = state..addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _state?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final usage = await RuleUsage.load();
    if (!mounted) return;
    setState(() {
      _matches = {for (final rule in _state!.categoryRules) rule.id: usage.count([rule.pattern])};
      _open = usage.count(activeRules(_state!).map((rule) => rule.pattern), unassigned: true);
    });
  }

  Future<void> _reorder(int from, int to) async {
    final rules = [..._state!.categoryRules];
    rules.insert(to, rules.removeAt(from));
    setState(() => _dragged = rules);
    await saveRuleOrder(_state!, rules);
    if (mounted) setState(() => _dragged = null);
  }

  Future<void> _apply(List<CategoryRule> rules) async {
    final count = await applyRules(_state!, rules);
    if (mounted) context.showSnackBar("rulesApplied", placeholders: {"count": "$count"});
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final pro = widget.pro ?? state.proStatusIsSet(simplePro: true);
    final rules = _dragged ?? state.categoryRules;
    final active = activeRules(state);
    final open = pro ? _open : 0;
    final mute = TextStyle(fontSize: 14, color: context.pb.mute);
    void add() => _editRule(context, CategoryRule(pattern: "", categoryId: -1, position: state.categoryRules.length));

    return Scaffold(
      appBar: AppBar(title: Text(I18n.translate("rules"))),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              slivers: [
                SliverList.list(children: [
                  Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 16), child: Text(I18n.translate("rulesInfo"), style: mute)),
                  if (!pro) PBCard(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Row(spacing: 12, children: [Icon(Icons.lock_outline_rounded, color: context.pb.accent), Expanded(child: Text(I18n.translate("rulesPro")))]),
                        if (Platform.isAndroid || Platform.isIOS)
                          TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InAppPurchaseScreen())), child: Text(I18n.translate("upgradeToPro"))),
                      ],
                    ),
                  ),
                  if (open > 0) Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    child: FilledButton.tonalIcon(
                      onPressed: () => _apply(active),
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 20),
                      label: Text(I18n.translate("applyRules", placeholders: {"count": "$open"}), textAlign: TextAlign.center),
                    ),
                  ),
                ]),
                if (rules.isEmpty)
                  SliverToBoxAdapter(child: EmptyHint(icon: Icons.rule_rounded, text: I18n.translate("noRules")))
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverReorderableList(
                      itemCount: rules.length,
                      onReorderItem: _reorder,
                      itemBuilder: (context, index) => _row(context, state, rules, index, pro),
                    ),
                  ),
                if (pro) SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
                    child: Align(child: FilledButton.icon(onPressed: add, icon: const Icon(Icons.add_rounded, size: 20), label: Text(I18n.translate("addRule")))),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, BudgetState state, List<CategoryRule> rules, int index, bool pro) {
    final rule = rules[index];
    final category = state.bookableCategories.where((c) => c.categoryId == rule.categoryId).firstOrNull;
    final detail = category == null
      ? I18n.translate("ruleUnavailable")
      : "${category.displayName} \u00B7 ${I18n.translate("ruleMatches", placeholders: {"count": "${_matches[rule.id] ?? 0}"})}";
    const radius = Radius.circular(18);
    return Material(
      key: ValueKey(rule.id),
      color: context.pb.surface,
      borderRadius: BorderRadius.vertical(top: index == 0 ? radius : Radius.zero, bottom: index == rules.length - 1 ? radius : Radius.zero),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 6),
        leading: category == null ? const CategoryTile(color: Colors.grey, icon: Icons.pause_rounded) : CategoryTile.of(category),
        title: Text("\u201E${rule.pattern}\u201C", maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(detail, style: TextStyle(fontSize: 13, color: context.pb.mute)),
        onTap: pro ? () => _editRule(context, rule) : null,
        trailing: !pro || rules.length < 2 ? null : ReorderableDragStartListener(
          index: index,
          child: Tooltip(message: I18n.translate("planReorder"), child: const SizedBox(width: 44, height: 44, child: Icon(Icons.drag_handle_rounded))),
        ),
      ),
    );
  }
}

class _RuleEditor extends StatefulWidget {
  final CategoryRule rule;
  final RuleUsage usage;

  const _RuleEditor({required this.rule, required this.usage});

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final _pattern = TextEditingController(text: widget.rule.pattern);
  late int? _categoryId;
  Timer? _debounce;
  int _matches = 0;
  int _open = 0;
  bool _applyNow = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    final bookable = context.read<BudgetState>().bookableCategories.map((c) => c.categoryId);
    _categoryId = widget.rule.categoryId != -1 && bookable.contains(widget.rule.categoryId) ? widget.rule.categoryId : null;
    _count();
  }

  void _count() {
    final pattern = _pattern.text.trim();
    _matches = pattern.length < 2 ? 0 : widget.usage.count([pattern]);
    _open = pattern.length < 2 ? 0 : widget.usage.count([pattern], unassigned: true);
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () => setState(_count));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _pattern.dispose();
    super.dispose();
  }

  Future<void> _pickCategory() async {
    final id = await showCategoryPicker(context, title: I18n.translate("chooseCategory"), selected: _categoryId, withUnassigned: false);
    if (id != null && mounted) setState(() => _categoryId = id);
  }

  Future<void> _save() async {
    final pattern = _pattern.text.trim();
    if (pattern.length < 2 || _categoryId == null) {
      setState(() => _submitted = true);
      return;
    }
    final state = context.read<BudgetState>();
    final navigator = Navigator.of(context);
    final rule = widget.rule
      ..pattern = pattern
      ..categoryId = _categoryId!;
    await state.saveCategoryRule(rule);
    if (_applyNow) await applyRules(state, [rule]);
    navigator.pop();
  }

  Future<void> _delete() async {
    final state = context.read<BudgetState>();
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final rule = widget.rule;
    await state.deleteCategoryRule(rule);
    navigator.pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        persist: false,
        content: Text(I18n.translate("expenseDeleted", placeholders: {"name": "\u201E${rule.pattern}\u201C"})),
        // the deletion cleared the id, so this adds it again
        action: SnackBarAction(label: I18n.translate("undo"), onPressed: () => state.saveCategoryRule(rule)),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final category = state.categories.where((c) => c.categoryId == _categoryId).firstOrNull;
    final valid = _pattern.text.trim().length >= 2;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitle(I18n.translate(widget.rule.id == null ? "addRule" : "editRule")),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.paddingOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                TextField(
                  controller: _pattern,
                  autofocus: widget.rule.pattern.isEmpty,
                  decoration: InputDecoration(
                    labelText: I18n.translate("rulePattern"),
                    helperText: valid ? I18n.translate("ruleMatches", placeholders: {"count": "$_matches"}) : "",
                    errorText: _submitted && !valid ? I18n.translate("rulePatternMissing") : null,
                  ),
                  onChanged: _onChanged,
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _pickCategory,
                  child: InputDecorator(
                    isEmpty: category == null,
                    decoration: InputDecoration(
                      labelText: I18n.translate("planCategory"),
                      suffixIcon: const Icon(Icons.expand_more_rounded),
                      errorText: _submitted && category == null ? I18n.translate("chooseCategory") : null,
                    ),
                    child: category == null ? null : Text(category.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                if (_open > 0) CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(I18n.translate("applyRules", placeholders: {"count": "$_open"}), style: const TextStyle(fontSize: 15)),
                  value: _applyNow,
                  onChanged: (value) => setState(() => _applyNow = value!),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    if (widget.rule.id != null) TextButton(
                      style: TextButton.styleFrom(foregroundColor: context.pb.danger),
                      onPressed: _delete,
                      child: Text(I18n.translate("delete")),
                    ),
                    FilledButton(onPressed: _save, child: Text(I18n.translate("save"))),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
