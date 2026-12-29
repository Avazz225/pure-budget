import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';
import 'package:jne_household_app/models/design_state.dart';
import 'package:jne_household_app/pages/shell.dart';
import 'package:jne_household_app/services/app_tour.dart';
import 'package:jne_household_app/widgets_shared/glass_surface.dart';
import 'package:provider/provider.dart';
import 'package:showcaseview/showcaseview.dart';

/// Floating bottom navigation with the button for a new expense next to it.
class PillNavigation extends StatelessWidget {
  final ShellPage page;
  final ValueChanged<ShellPage> onSelect;
  final Widget addButton;

  const PillNavigation({super.key, required this.page, required this.onSelect, required this.addButton});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final glass = glassCardActive(context);
    Widget pill = Container(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: Color.lerp(c.surface, c.ink, Theme.brightnessOf(context) == Brightness.dark ? .06 : 0)!.withValues(alpha: glass ? .55 : .94),
        borderRadius: BorderRadius.circular(31),
        border: Border.all(color: c.line),
      ),
      child: Row(children: [for (final p in ShellPage.values) Expanded(child: _NavItem(page: p, selected: p == page, onTap: () => onSelect(p)))]),
    );
    if (glass) pill = BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: pill);

    return DecoratedBox(
      decoration: BoxDecoration(gradient: LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [c.bg.withValues(alpha: 0), c.bg.withValues(alpha: context.watch<DesignState>().appBackgroundSolid ? .95 : 0)],
      )),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 16, 14, bottom > 0 ? bottom - 6 : 14),
        child: Row(children: [
          Expanded(
            child: DecoratedBox(
              decoration: const ShapeDecoration(shape: StadiumBorder(), shadows: [BoxShadow(color: Color(0x1F000000), blurRadius: 24, offset: Offset(0, 8))]),
              child: ClipRRect(borderRadius: BorderRadius.circular(31), child: pill),
            ),
          ),
          const SizedBox(width: 10),
          addButton,
        ]),
      ),
    );
  }
}

class PillAddButton extends StatelessWidget {
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const PillAddButton({super.key, required this.onTap, required this.onLongPress});

  @override
  Widget build(BuildContext context) => Semantics(
    label: I18n.translate("newExpense"),
    button: true,
    child: Material(
      color: context.pb.accent,
      shape: const CircleBorder(),
      elevation: 4,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox.square(dimension: 62, child: Icon(Icons.add_rounded, size: 30, color: context.pb.onAccent)),
      ),
    ),
  );
}

/// Bottom navigation over the full width.
class BarNavigation extends StatelessWidget {
  final ShellPage page;
  final ValueChanged<ShellPage> onSelect;

  const BarNavigation({super.key, required this.page, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final bar = DecoratedBox(
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.line))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
          child: Row(children: [
            for (final p in ShellPage.values)
              Expanded(child: _NavItem(page: p, selected: p == page, material: true, onTap: () => onSelect(p))),
          ]),
        ),
      ),
    );
    return glassBlurWrap(context, bar);
  }
}

class _NavItem extends StatelessWidget {
  final ShellPage page;
  final bool selected;

  /// Marks the open page with a filled shape behind the icon.
  final bool material;
  final VoidCallback onTap;

  const _NavItem({required this.page, required this.selected, required this.onTap, this.material = false});

  @override
  Widget build(BuildContext context) {
    final c = context.pb;
    final label = I18n.translate(page.labelKey);
    Widget icon = Icon(selected ? page.selectedIcon : page.icon, size: 24, color: selected ? (material ? c.onSoft : c.accent) : c.mute);
    if (material) {
      icon = AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
        height: 32,
        constraints: const BoxConstraints(maxWidth: 60),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: selected ? c.soft : c.soft.withValues(alpha: 0), borderRadius: BorderRadius.circular(16)),
        child: icon,
      );
    }
    icon = switch (page) {
      ShellPage.overview => AppTour.step(stepKey: AppTour().keyBottomNavHome, titleKey: "tourHomeTitle", descKey: "tourHomeDesc", tooltipPosition: TooltipPosition.top, child: icon),
      ShellPage.stats => AppTour.step(stepKey: AppTour().keyBottomNavStats, titleKey: "tourStatsTitle", descKey: "tourStatsDesc", tooltipPosition: TooltipPosition.top, child: icon),
      _ => icon,
    };
    return Semantics(
      selected: selected,
      button: true,
      child: InkResponse(
        onTap: onTap,
        radius: 34,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                    style: TextStyle(fontSize: material ? 12 : 10.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? c.accent : c.mute),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A floating, fully rounded ("pill shaped") navigation bar — the new default
/// `navBarStyle` look. Built on Material 3's [NavigationBar], which already
/// renders a pill-shaped ([StadiumBorder]) selection indicator behind the
/// active destination; this just floats it in a rounded translucent container
/// and (Pro + Liquid Glass) blurs whatever sits behind it via [glassBlurWrap].
Widget pillNavBar(
  BuildContext context, {
  required List<NavigationDestination> destinations,
  required int selectedIndex,
  required ValueChanged<int> onDestinationSelected,
}) {
  final designState = Provider.of<DesignState>(context);
  const radius = 32.0;

  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: glassBlurWrap(
        context,
        NavigationBarTheme(
          data: NavigationBarThemeData(
            height: 64,
            backgroundColor: (designState.appBackgroundSolid) ? Theme.of(context).cardColor : Theme.of(context).cardColor.withValues(alpha: .4),
            indicatorShape: const StadiumBorder(),
            indicatorColor: Colors.transparent,
            labelTextStyle: WidgetStateProperty.resolveWith((states) {
              final color = states.contains(WidgetState.selected)
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurface.withValues(alpha: .55);
              return TextStyle(color: color, fontSize: 12);
            }),
            iconTheme: WidgetStateProperty.resolveWith((states) {
              final color = states.contains(WidgetState.selected)
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurface.withValues(alpha: .55);
              return IconThemeData(color: color);
            }),
          ),
          child: NavigationBar(
            destinations: destinations,
            selectedIndex: selectedIndex,
            onDestinationSelected: onDestinationSelected,
            labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          ),
        ),
        borderRadius: radius,
      ),
    ),
  );
}
