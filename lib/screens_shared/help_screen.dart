import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/helper/free_restrictions.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/keys.dart';
import 'package:jne_household_app/screens_shared/settings/settings_about.dart';

class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  static const helpIds = [
    "cat_help_general",
    "helpOldRanges",
    "helpBusinessDay",
    "helpScanner",
    "helpScannerLoc",
    "helpExport",
    "helpExportSecurity",
    "helpDataStorage",

    "cat_help_expenses",
    "helpAdd",
    "helpEdit",
    "helpRemove",
    "helpMoveExp",
    "helpRanges",
    "helpShowRemaining",

    "cat_help_cat",
    "helpAddCat",
    "helpEditCat",
    "helpRemCat",
    "helpRemCatExpense",
    "helpCatOrder",

    "cat_help_autoexp",
    "helpAutoExp",
    "helpEditAutoExp",
    "helpRemAutoExp",
    "helpRemAutoExpOldExp",
    "helpMoveAuto",
    "helpAutoModes",
    "helpAutoChange",

    "cat_help_stats",
    "helpStatistics",
    "helpStatToSmall",
    "helpFilter",
    "helpYAxis",

    "cat_help_shared",
    "helpSharedDbGeneral",
    "helpSharedDbInvis",
    "helpSharedDbConnect",
    "helpSharedDbSec",
    "helpSharedDbKey",
    "helpSharedDbDisconnect",
    "helpSharedDbNoConnection",
    "helpSharedDbIndicator",
    "helpSharedDbResync",
    "helpRmDBSync",
    "helpRmDBRotate",
    "helpRmDBRefresh",

    "cat_help_other",
    "helpProUpgrade",

    "helpCryptic",
    "helpDev",

    "helpPrivacy"
  ];

  /// The answers name pages and buttons by their real labels.
  static String text(String id) => I18n.translate(id, placeholders: {
    for (final key in const ["start", "statistics", "categories", "fixedCost", "newCategory", "planAddFixed", "moveEntry", "delete", "unassigned", "settingsCategorySync"])
      key: I18n.translate(key),
    "bookings": I18n.translate("navBookings"),
    "planning": I18n.translate("navPlanning"),
    "appName": I18n.translate("appTitle"),
    "maxCategories": "$maxCategories",
    "maxFree": "$maxFreeRanges",
    "maxPro": "$maxProRanges",
  });

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The questions that match the search, under their category.
  Map<String, List<String>> _groups(String query) {
    final groups = <String, List<String>>{};
    for (final id in HelpScreen.helpIds) {
      if (id.startsWith("cat_help_")) {
        groups[id] = [];
      } else if (HelpScreen.text(id).toLowerCase().contains(query) || HelpScreen.text("${id}Ans").toLowerCase().contains(query)) {
        groups.values.last.add(id);
      }
    }
    return groups..removeWhere((_, ids) => ids.isEmpty);
  }

  Widget _question(String id, bool expanded) => ExpansionTile(
    // a new search starts with its hits open
    key: ValueKey("$id $expanded"),
    initiallyExpanded: expanded,
    shape: const Border(),
    collapsedShape: const Border(),
    title: Text(HelpScreen.text(id), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(HelpScreen.text("${id}Ans"), style: TextStyle(fontSize: 15, height: 1.45, color: context.pb.mute)),
      if (id == "helpPrivacy") TextButton(onPressed: openPrivacyPolicy, child: Text(I18n.translate("privacyPolicy"))),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final groups = _groups(query);
    final mute = context.pb.mute;

    return Scaffold(
      appBar: AppBar(title: Text(I18n.translate("help"))),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 24),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    controller: _search,
                    decoration: InputDecoration(
                      hintText: I18n.translate("search"),
                      prefixIcon: const Icon(Icons.search_rounded),
                      fillColor: context.pb.surface,
                      suffixIcon: query.isEmpty ? null : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                        onPressed: () => setState(_search.clear),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (groups.isEmpty) EmptyHint(icon: Icons.search_off_rounded, text: I18n.translate("noHelpFound")),
                for (final group in groups.entries) ...[
                  SectionTitle(HelpScreen.text(group.key)),
                  PBCard(child: Column(children: [for (final id in group.value) _question(id, query.isNotEmpty)])),
                ],
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(I18n.translate("appVersion", placeholders: {"version": appVersion}), style: TextStyle(fontSize: 14, color: mute)),
                      TextButton(onPressed: openPrivacyPolicy, child: Text(I18n.translate("privacyPolicy"))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
