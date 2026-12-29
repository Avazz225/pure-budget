import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/helper/default_values.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/export_import.dart';
import 'package:jne_household_app/screens_shared/settings/settings_widgets.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/widgets_shared/main/add_category.dart';
import 'package:jne_household_app/widgets_shared/main/autoexpenses.dart';
import 'package:jne_household_app/widgets_shared/main/bank_accounts.dart';
import 'package:jne_household_app/widgets_shared/main/category_list.dart';
import 'package:jne_household_app/widgets_shared/settings/language.dart';
import 'package:provider/provider.dart';

/// First start: leads through language, backup, currency, accounts, categories
/// and fixed costs. Every step can be skipped and changed later.
class AppSetupScreen extends StatefulWidget {
  const AppSetupScreen({super.key});

  @override
  State<AppSetupScreen> createState() => _AppSetupScreenState();
}

class _AppSetupScreenState extends State<AppSetupScreen> {
  static const _steps = 7;
  final _pages = PageController();
  int _step = 0;
  bool _importing = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int step) {
    FocusScope.of(context).unfocus();
    if (MediaQuery.disableAnimationsOf(context) || (step - _step).abs() > 1) {
      _pages.jumpToPage(step);
    } else {
      _pages.animateToPage(step, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  void _finish() => context.read<BudgetState>().setSetupComplete();

  Future<void> _import() async {
    setState(() => _importing = true);
    final result = await context.read<BudgetState>().importBackup();
    if (!mounted) return;
    setState(() => _importing = false);
    if (result == ImportResult.failed) context.showSnackBar("importFailed");
    if (result == ImportResult.success) _goTo(_steps - 1);
  }

  Widget _welcome(BudgetState state) => _Step(
    icon: Icons.donut_large_rounded,
    title: I18n.translate("introS1Title", placeholders: {"appName": I18n.translate("appTitle")}),
    text: I18n.translate("setupWelcomeBody"),
    children: [SettingsGroup(children: [Language(budgetState: state)])],
  );

  Widget _backup() => _Step(
    icon: Icons.settings_backup_restore_rounded,
    title: I18n.translate("setupBackupTitle"),
    text: I18n.translate("setupBackupBody"),
    children: [
      Center(
        child: OutlinedButton.icon(
          onPressed: _importing ? null : _import,
          icon: const Icon(Icons.folder_open_rounded),
          label: Text(I18n.translate("pickFile")),
        ),
      ),
    ],
  );

  Widget _currency(BudgetState state) {
    final currency = state.settings.currency;
    return _Step(
      icon: Icons.payments_rounded,
      title: I18n.translate("introS4Title"),
      children: [
        PBCard(
          padding: const EdgeInsets.all(16),
          child: CurrencyChips(value: currency, onSelected: state.updateCurrency),
        ),
        const SizedBox(height: 12),
        SettingsGroup(children: [
          SettingsRow(
            icon: Icons.edit_rounded,
            title: I18n.translate("enterCurrency"),
            subtitle: defaultCurrencies.contains(currency) ? null : currency,
            onTap: () => CurrencyDialog.show(context),
          ),
        ]),
      ],
    );
  }

  /// [AccountList] scrolls on its own.
  Widget _accounts() => Column(
    children: [
      _StepTitle(title: I18n.translate("setupAccountTitle"), text: I18n.translate("setupAccountBody")),
      const Expanded(child: AccountList()),
    ],
  );

  Widget _categories(BudgetState state) => CustomScrollView(
    slivers: [
      SliverToBoxAdapter(child: _StepTitle(title: I18n.translate("introS6Title"), text: I18n.translate("setupCategoriesBody"))),
      const PlannedCategories(),
      SliverPadding(
        padding: const EdgeInsets.all(12),
        sliver: SliverToBoxAdapter(child: AddCategory(budgetState: state, pro: state.proStatusIsSet(simplePro: true))),
      ),
    ],
  );

  Widget _fixedCosts() => ListView(
    children: [
      _StepTitle(title: I18n.translate("introS7Title"), text: I18n.translate("setupFixedBody")),
      const Padding(padding: EdgeInsets.fromLTRB(12, 0, 12, 12), child: AddFixedCost()),
      const FixedCostList(),
    ],
  );

  Widget _done() => _Step(
    icon: Icons.check_circle_rounded,
    title: I18n.translate("introS8Title"),
    text: I18n.translate("setupDoneBody"),
  );

  @override
  Widget build(BuildContext context) {
    final state = Provider.of<BudgetState>(context);
    final last = _step == _steps - 1;

    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _goTo(_step - 1);
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 8),
                    child: Row(
                      spacing: 16,
                      children: [
                        Expanded(
                          child: Semantics(
                            label: "${_step + 1} / $_steps",
                            child: ExcludeSemantics(child: BudgetBar(value: (_step + 1) / _steps, color: context.pb.accent)),
                          ),
                        ),
                        Visibility.maintain(
                          visible: !last,
                          child: TextButton(onPressed: last ? null : _finish, child: Text(I18n.translate("skip"))),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PageView(
                      controller: _pages,
                      onPageChanged: (step) => setState(() => _step = step),
                      children: [_welcome(state), _backup(), _currency(state), _accounts(), _categories(state), _fixedCosts(), _done()],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      spacing: 12,
                      children: [
                        if (_step > 0)
                          IconButton(tooltip: I18n.translate("back"), onPressed: () => _goTo(_step - 1), icon: const Icon(Icons.arrow_back_rounded)),
                        Expanded(
                          child: FilledButton(
                            onPressed: last ? _finish : () => _goTo(_step + 1),
                            child: Text(I18n.translate(last ? "introFinish" : "continue"), textAlign: TextAlign.center),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepTitle extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? text;

  const _StepTitle({this.icon, required this.title, this.text});

  @override
  Widget build(BuildContext context) {
    final align = icon == null ? TextAlign.start : TextAlign.center;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        crossAxisAlignment: icon == null ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
        spacing: 8,
        children: [
          if (icon != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Icon(icon, size: 64, color: context.pb.accent)),
          Semantics(header: true, child: Text(title, textAlign: align, style: const TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w700))),
          if (text != null) Text(text!, textAlign: align, style: TextStyle(fontSize: 16, height: 1.4, color: context.pb.mute)),
        ],
      ),
    );
  }
}

/// A step with little content, centered as long as it fits.
class _Step extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? text;
  final List<Widget> children;

  const _Step({required this.icon, required this.title, this.text, this.children = const []});

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_StepTitle(icon: icon, title: title, text: text), ...children],
      ),
    ),
  );
}
