import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/helper/background_gradients.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/design/widgets.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/logger.dart';
import 'package:jne_household_app/services/text_formatter.dart';
import 'package:jne_household_app/models/budget_state.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/widgets_shared/app_background.dart';
import 'package:jne_household_app/widgets_shared/buttons.dart';
import 'package:jne_household_app/widgets_shared/dialogs/adaptive_alert_dialog.dart';
import 'package:jne_household_app/widgets_shared/dialogs/color_picker_dialog.dart';
import 'package:jne_household_app/widgets_shared/home/overview_category.dart';
import 'package:provider/provider.dart';

// Stored value and label of each choice, in the order they are shown. The value
// that every install starts with follows the design of the app.
const Map<int, String> mainMenuStyles = {0: "mainMenuStyle_variant_1", 1: "mainMenuStyle_variant_2"};
const Map<int, String> addExpenseStyles = {1: "defaultAccount", 0: "addExpenseStyle_variant_1", 2: "addExpenseStyle_variant_2"};
const Map<int, String> arcStyles = {0: "defaultAccount", 3: "arcstyle_variant_1", 1: "arcstyle_variant_2", 2: "arcstyle_variant_3"};
const Map<int, String> categoryMainStyles = {
  0: "defaultAccount", 4: "categoryMainStyle_variant_1", 1: "categoryMainStyle_variant_2", 2: "categoryMainStyle_variant_3", 3: "categoryMainStyle_variant_4",
};
const Map<int, String> navBarStyles = {0: "defaultAccount", 2: "navBarStyle_variant_1", 1: "navBarStyle_variant_2"};

class CustomizationScreen extends StatefulWidget {
  const CustomizationScreen({super.key});

  @override
  State<CustomizationScreen> createState() => _CustomizationScreenState();
}

class _CustomizationScreenState extends State<CustomizationScreen> {
  late final DesignState _design = context.read<DesignState>();
  late final _widthController = TextEditingController(text: _arcWidth.round().toString());
  late final _percentController = TextEditingController(text: _arcPercent.round().toString());

  // sliders are saved when they are let go
  late double _arcWidth = (_design.arcWidth * 100).roundToDouble();
  late double _arcPercent = _design.arcPercent.roundToDouble();
  late double _blurIntensity = _design.blurIntensity * 100;
  late final Map<String, dynamic> _customGradient = Map.of(_design.customGradient);

  @override
  void initState() {
    super.initState();
    if (_customGradient['colors']?.isEmpty ?? true) {
      _customGradient['colors'] = [Colors.blue, Colors.purple];
    }
  }

  @override
  void dispose() {
    _widthController.dispose();
    _percentController.dispose();
    super.dispose();
  }

  bool isDesktop() {
    return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  }

  void showDialogPreview() {
    showDialog(
      context: context,
      builder: (context) {
        return AdaptiveAlertDialog(
          title: Text(I18n.translate("preview")),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(I18n.translate("done")),
            )
          ],
        );
      }
    );
  }

  void showCustomBackgroundImagePicker() async {
    final designState = Provider.of<DesignState>(context, listen: false);
    try {
      final path = (await FilePicker.pickFile(type: FileType.image))?.path;
      if (path != null) designState.updateCustomBackgroundPath(path);
    } catch (e) {
      Logger().error("Could not pick file: $e", tag: "customization");
    }
  }

  void showAppBackgroundPicker(){
    final designState = Provider.of<DesignState>(context, listen: false);
    final height = MediaQuery.of(context).size.height / 3;
    final width = MediaQuery.of(context).size.width / 3;
    showDialog(
      context: context, 
      builder: (context) {
        return AdaptiveAlertDialog(
          title: Text(I18n.translate("appBackground")),
          content: SingleChildScrollView(
            child: Column(
              children: 
                List.generate(gradients.length, (i) {
                  return GestureDetector(
                    onTap: () async {
                      final navigator = Navigator.of(context);
                      await designState.updateCustomBackgroundPath("none");
                      await designState.updateAppBackground(i);
                      navigator.pop();
                    },
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox(
                        height: height,
                        width: width,
                        child: AppBackground(imagePath: "none", gradientOption: i, blur: designState.customBackgroundBlur, customGradient: designState.customGradient)
                      )
                    )
                  );
                }
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(I18n.translate("done")),
            )
          ],
        );
      }
    );
  }

  void showAppBackgroundCustomizer() {
    final designState = Provider.of<DesignState>(context, listen: false);
    final height = MediaQuery.of(context).size.height / 3;
    final width = MediaQuery.of(context).size.width / 3;

    showDialog(
      context: context, 
      builder: (context) {
        return AdaptiveAlertDialog(
          title: Text(I18n.translate("configCustomBackground")),
          content: StatefulBuilder(
          builder: (context, setState) {
            final List<Color> colors = List<Color>.from(_customGradient['colors'] ?? []);
            int type = _customGradient['type'] ?? 0;
              return SingleChildScrollView(
                child: Column(
                  children: [
                    Text(I18n.translate("gradientColors"), style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 200,
                      width: 200,
                      child: ReorderableListView(
                        shrinkWrap: true,
                        onReorderItem: (fromIndex, toIndex) {
                          setState(() {
                            final color = colors.removeAt(fromIndex);
                            colors.insert(toIndex, color);
                            _customGradient['colors'] = colors;
                          });
                        },
                        children: [
                          for (int i = 0; i < colors.length; i++)
                            ListTile(
                              key: ValueKey("color_$i"),
                              leading: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: colors[i],
                                  border: Border.all(color: Colors.black26),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                              title: Text(I18n.translate("color", placeholders: {"index": (i + 1).toString()})),
                              trailing: (colors.length > 2) ? IconButton(
                                tooltip: I18n.translate("delete"),
                                icon: const Icon(Icons.delete_rounded, color: Colors.red),
                                onPressed: () {
                                  setState(() {
                                    colors.removeAt(i);
                                    _customGradient['colors'] = colors;
                                  });
                                },
                              ): null,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final newColor = await openColorPickerDialog(context, Colors.white);
                        setState(() {
                          colors.add(newColor);
                          _customGradient['colors'] = colors;
                        });
                      },
                      icon: const Icon(Icons.add),
                      label: Text(I18n.translate("addColor")),
                    ),
                    const SizedBox(height: 16),
                    Text(I18n.translate("gradientType"), style: const TextStyle(fontWeight: FontWeight.bold)),
                    Slider(
                      min: 1,
                      max: 9,
                      divisions: 8,
                      value: type.toDouble() + 1,
                      label: (type + 1).toString(),
                      onChanged: (val) {
                        setState(() {
                          type = val.round() - 1;
                          _customGradient['type'] = type;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Container(
                      margin: const EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox(
                        height: height,
                        width: width,
                        child: AppBackground(imagePath: "none", gradientOption: -1, blur: designState.customBackgroundBlur, customGradient: _customGradient)
                      )
                    )
                  ]
                ),
              );
            }
          ),
          actions: [
            FilledButton(
              onPressed: () async {
                final navigator = Navigator.of(context);
                await designState.updateCustomBackgroundPath("none");
                await designState.updateAppBackground(-1);
                await designState.updateCustomGradient(_customGradient);
                navigator.pop();
              },
              child: Text(I18n.translate("done")),
            )
          ],
        );
      }
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<BudgetState>();
    final design = context.watch<DesignState>();
    final pro = state.proStatusIsSet(simplePro: true);
    final example = state.categories.firstOrNull;
    final button = design.mainMenuStyle == 0 ? glassButton : flatButton;

    return Scaffold(
      appBar: AppBar(title: Text(I18n.translate("customization"))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                _Group(children: [
                  _label("theme"),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: PBSegments<ThemeMode>(
                      items: {
                        ThemeMode.system: I18n.translate("themeSystem"),
                        ThemeMode.light: I18n.translate("themeLight"),
                        ThemeMode.dark: I18n.translate("themeDark"),
                      },
                      value: design.themeMode,
                      onChanged: design.updateThemeMode,
                    ),
                  ),
                ]),
                if (!pro)
                  Padding(padding: const EdgeInsets.all(20), child: Text(I18n.translate("proFeature"), style: TextStyle(color: context.pb.mute)))
                else ...[
                  _Group(children: [
                    if (isDesktop()) _switch("layoutMainVertical", design.layoutMainVertical, design.updateLayoutMainVertical),
                    _switch("intervalSelection", design.intervalStyle == 1, (value) => design.updateIntervalStyle(value ? 1 : 0)),
                    _switch("liquidGlassMode", design.liquidGlassMode, design.updateLiquidGlassMode),
                    _switch("dialogSolidBackground", !design.dialogSolidBackground, (value) => design.updateDialogSolidBackground(!value)),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: OutlinedButton(onPressed: showDialogPreview, child: Text(I18n.translate("showPreview"))),
                    ),
                  ]),
                  _Group(children: [
                    _choice("navBarStyle", navBarStyles, design.navBarStyle, design.updateNavBarStyle),
                    if (isDesktop()) ...[
                      _choice("mainMenuStyle", mainMenuStyles, design.mainMenuStyle, design.updateMainMenuStyle),
                      Center(child: Padding(padding: const EdgeInsets.only(bottom: 12), child: button(context, () {}, label: I18n.translate("preview")))),
                    ],
                  ]),
                  _Group(children: [
                    _choice("addExpenseStyle", addExpenseStyles, design.addExpenseStyle, design.updateAddExpenseStyle),
                    _choice("categoryMainStyle", categoryMainStyles, design.categoryMainStyle, design.updateCategoryMainStyle),
                    if (example != null) Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: OverviewCategory(
                        category: example, currency: state.settings.currency, style: design.categoryMainStyle,
                        trailing: design.addExpenseStyle == 1 ? null : CategoryAddButton(name: example.displayName, labeled: design.addExpenseStyle == 2, onPressed: () {}),
                      ),
                    ),
                  ]),
                  _Group(children: [
                    _choice("arcStyle", arcStyles, design.arcStyle, design.updateArcStyle),
                    if (design.arcStyle == 0 || design.arcStyle == 3) ...[
                      _switch("arcSegmentsRounded", design.arcSegmentsRounded, design.updateArcSegmentsRounded),
                      _percent("arcWidth", _arcWidth, 20, _widthController, (value) => _arcWidth = value, (value) => design.updateArcWidth(value / 100)),
                      _percent("arcPercent", _arcPercent, 5, _percentController, (value) => _arcPercent = value, design.updateArcPercent),
                    ],
                  ]),
                  _Group(children: [
                    _switch("appBackgroundSolid", design.appBackgroundSolid, design.updateAppBackgroundSolid),
                    if (!design.appBackgroundSolid) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Wrap(spacing: 8, runSpacing: 8, children: [
                          OutlinedButton(onPressed: showAppBackgroundPicker, child: Text(I18n.translate("appBackground"))),
                          OutlinedButton(onPressed: showAppBackgroundCustomizer, child: Text(I18n.translate("configCustomBackground"))),
                          OutlinedButton(onPressed: showCustomBackgroundImagePicker, child: Text(I18n.translate("customBackgroundPath"))),
                        ]),
                      ),
                      _switch("customBackgroundBlur", design.customBackgroundBlur, design.updateCustomBackgroundBlur),
                      if (design.customBackgroundBlur) ...[
                        _label("blurIntensity"),
                        Slider(
                          value: _blurIntensity.clamp(0, 600),
                          max: 600,
                          onChanged: (value) => setState(() => _blurIntensity = value.roundToDouble()),
                          onChangeEnd: (value) => design.updateBlurIntensity(value.roundToDouble() / 100),
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(height: 260, child: AppBackground(
                            imagePath: design.customBackgroundPath, gradientOption: design.appBackground, blur: design.customBackgroundBlur,
                            blurIntensity: _blurIntensity / 100, customGradient: design.customGradient,
                          )),
                        ),
                      ),
                    ],
                  ]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String key) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Text(I18n.translate(key), style: const TextStyle(fontSize: 16)),
  );

  Widget _switch(String key, bool value, ValueChanged<bool> onChanged) => SwitchListTile(
    title: Text(I18n.translate(key)),
    value: value,
    onChanged: onChanged,
  );

  Widget _choice(String key, Map<int, String> variants, int value, ValueChanged<int> onChanged) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: DropdownButtonFormField<int>(
      initialValue: variants.containsKey(value) ? value : variants.keys.first,
      isExpanded: true,
      decoration: InputDecoration(labelText: I18n.translate(key)),
      items: [for (final variant in variants.entries) DropdownMenuItem(value: variant.key, child: Text(I18n.translate(variant.value)))],
      onChanged: (value) => onChanged(value!),
    ),
  );

  Widget _percent(String key, double value, double min, TextEditingController controller, ValueChanged<double> onDrag, ValueChanged<double> onSave) {
    void apply(double value) {
      final rounded = value.clamp(min, 100.0).roundToDouble();
      setState(() => onDrag(rounded));
      controller.text = rounded.toStringAsFixed(0);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _label(key),
        Row(children: [
          Expanded(child: Slider(value: value.clamp(min, 100), min: min, max: 100, onChanged: apply, onChangeEnd: (value) => onSave(value.roundToDouble()))),
          SizedBox(
            width: 84,
            child: TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(suffixText: I18n.translate("percent")),
              onSubmitted: (text) {
                final parsed = parseAmount(text);
                if (parsed == null) return;
                apply(parsed);
                onSave(parsed.clamp(min, 100.0).roundToDouble());
              },
            ),
          ),
          const SizedBox(width: 16),
        ]),
      ]),
    );
  }
}

class _Group extends StatelessWidget {
  final List<Widget> children;

  const _Group({required this.children});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: PBCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
  );
}
