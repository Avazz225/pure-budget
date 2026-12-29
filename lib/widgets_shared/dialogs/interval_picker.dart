import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/interval.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';

/// "Dezember", "Dezember 2025" or "25. Nov. – 24. Dez.", in the app language.
/// The end of an interval is the first day after it. [short] always names the year.
String intervalLabel(PBInterval interval, {bool short = false, DateTime? now}) {
  final locale = I18n.getLocaleString();
  final year = (now ?? DateTime.now()).year;
  final start = interval.start;
  final last = DateTime(interval.end.year, interval.end.month, interval.end.day - 1);
  if (start.day == 1 && interval.end.day == 1 && start.month == last.month) {
    if (short) return DateFormat.yMMM(locale).format(start);
    return (start.year == year ? DateFormat.MMMM(locale) : DateFormat.yMMMM(locale)).format(start);
  }
  final end = short || last.year != year ? DateFormat.yMMMd(locale) : DateFormat.MMMd(locale);
  return "${DateFormat.MMMd(locale).format(start)} – ${end.format(last)}";
}

/// Arrows around the selected period; tapping its name opens the list.
class PeriodSwitcher extends StatelessWidget {
  final BudgetState state;

  const PeriodSwitcher({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final range = state.range;
    if (range >= state.budgetRanges.length) return const SizedBox.shrink();
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      IconButton(
        tooltip: I18n.translate("previousPeriod"),
        onPressed: range + 1 < state.budgetRanges.length ? () => state.updateRangeSelection(range + 1) : null,
        icon: const Icon(Icons.chevron_left_rounded),
      ),
      Flexible(child: TextButton(
        style: TextButton.styleFrom(foregroundColor: context.pb.ink),
        onPressed: () => selectInterval(context, state),
        child: Text(intervalLabel(state.budgetRanges[range]), textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      )),
      IconButton(
        tooltip: I18n.translate("nextPeriod"),
        onPressed: range > 0 ? () => state.updateRangeSelection(range - 1) : null,
        icon: const Icon(Icons.chevron_right_rounded),
      ),
    ]);
  }
}

void selectInterval(BuildContext context, BudgetState budgetState) {
  showDialog(
    context: context,
    builder: (context) => AdaptiveAlertDialog(
      title: Text(I18n.translate("selectInterval")),
      content: IntervalPicker(
        selectedIndex: budgetState.range,
        budgetRanges: budgetState.budgetRanges,
        onIntervalSelected: (index) {
          budgetState.updateRangeSelection(index);
          Navigator.of(context).pop();
        },
      ),
    ),
  );
}

class IntervalPicker extends StatelessWidget {
  final int selectedIndex;
  final List<PBInterval> budgetRanges;
  final ValueChanged<int> onIntervalSelected;

  const IntervalPicker({
    super.key,
    required this.selectedIndex,
    required this.budgetRanges,
    required this.onIntervalSelected,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.maxFinite,
      child: RadioGroup<int>(
        groupValue: selectedIndex,
        onChanged: (value) {
          if (value != null) onIntervalSelected(value);
        },
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: budgetRanges.length,
          itemBuilder: (context, index) => RadioListTile<int>(
            title: Text(intervalLabel(budgetRanges[index])),
            subtitle: index == 0 ? Text(I18n.translate("currentRange")) : null,
            value: index,
          ),
        ),
      ),
    );
  }
}
