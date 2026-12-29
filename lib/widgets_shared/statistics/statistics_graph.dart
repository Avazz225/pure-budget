import 'dart:math';

import 'package:flutter/material.dart';
import 'package:jne_household_app/design/money.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/i18n/i18n.dart';

/// One bar. Its parts are stacked, negative ones below the zero line.
class ChartBar {
  final String label;

  /// Second line below the label, for the year.
  final String? sublabel;
  final List<({double value, Color color})> parts;

  /// Height of the budget line above this bar, null or 0 for none.
  final double? budget;

  /// Marks the bar with a warning icon.
  final bool flagged;
  final bool current;

  /// Read out for this bar.
  final String semantics;

  const ChartBar({required this.label, this.sublabel, required this.parts, this.budget, this.flagged = false, this.current = false, required this.semantics});

  double get top => parts.fold(0.0, (sum, p) => p.value > 0 ? sum + p.value : sum);
  double get bottom => parts.fold(0.0, (sum, p) => p.value < 0 ? sum + p.value : sum);
}

/// Bars with a dashed budget line and an optional mean line. It always fits its
/// width; tapping or dragging selects a bar.
class StatisticsGraph extends StatelessWidget {
  final List<ChartBar> bars;
  final List<double> mean;
  final int? selected;
  final ValueChanged<int?> onSelect;
  final String currency;
  final String semanticsLabel;

  const StatisticsGraph({super.key, required this.bars, this.mean = const [], required this.selected, required this.onSelect, required this.currency, required this.semanticsLabel});

  @override
  Widget build(BuildContext context) {
    final focused = selected ?? max(0, bars.lastIndexWhere((bar) => bar.parts.isNotEmpty));
    String? describe(int index) => index < 0 || index >= bars.length ? null : bars[index].semantics;

    return LayoutBuilder(builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
      final painter = _GraphPainter(
        bars: bars, mean: mean, selected: selected, currency: currency, colors: context.pb, scaler: scaler,
        font: DefaultTextStyle.of(context).style.fontFamily, maxWidth: constraints.maxWidth,
      );
      return Semantics(
        container: true,
        label: semanticsLabel,
        value: describe(focused),
        increasedValue: describe(focused + 1),
        decreasedValue: describe(focused - 1),
        onIncrease: focused + 1 < bars.length ? () => onSelect(focused + 1) : null,
        onDecrease: focused > 0 ? () => onSelect(focused - 1) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: (details) {
            final index = painter.barAt(details.localPosition.dx);
            onSelect(index == selected ? null : index);
          },
          onHorizontalDragUpdate: (details) {
            final index = painter.barAt(details.localPosition.dx);
            if (index != selected) onSelect(index);
          },
          child: CustomPaint(size: Size(constraints.maxWidth, 220 + scaler.scale(28)), painter: painter),
        ),
      );
    });
  }
}

class _GraphPainter extends CustomPainter {
  final List<ChartBar> bars;
  final List<double> mean;
  final int? selected;
  final String currency;
  final PBColors colors;
  final TextScaler scaler;
  final String? font;

  late final double _step;
  late final double _high;
  late final double _low;
  late final List<(double, TextPainter)> _ticks;
  late final double _left;
  late final double _slot;

  _GraphPainter({required this.bars, required this.mean, required this.selected, required this.currency, required this.colors, required this.scaler, required this.font, required double maxWidth}) {
    final high = [0.0, ...mean, for (final bar in bars) ...[bar.top, bar.budget ?? 0.0]].reduce(max);
    final low = [0.0, ...mean, for (final bar in bars) bar.bottom].reduce(min);
    _step = _niceStep(high - low);
    // room for the warning icon and the text on the budget line
    _high = max(high + (high - low) * .1, _step);
    _low = low;
    _ticks = [
      for (int i = (_low / _step).ceil(); i * _step <= _high; i++)
        (i * _step, _text(_tickLabel(i * _step), 11, colors.mute)),
    ];
    _left = _ticks.map((tick) => tick.$2.width).reduce(max) + 8;
    _slot = (maxWidth - _left) / max(1, bars.length);
  }

  static double _niceStep(double span) {
    if (span <= 0) return 1;
    final raw = span / 4;
    final power = pow(10, (log(raw) / ln10).floor()).toDouble();
    return [1, 2, 2.5, 5, 10].map((f) => f * power).firstWhere((step) => step >= raw, orElse: () => 10 * power);
  }

  /// The currency is named in the texts around the chart.
  String _tickLabel(double value) {
    final text = formatMoney(value, "", cents: _step < 1);
    return text.substring(0, text.length - 1);
  }

  int barAt(double x) => ((x - _left) / _slot).floor().clamp(0, bars.length - 1);

  TextPainter _text(String text, double size, Color color, {bool bold = false, String? family}) => TextPainter(
    text: TextSpan(text: text, style: TextStyle(fontSize: size, color: color, fontFamily: family ?? font, fontWeight: bold ? FontWeight.w600 : null, height: 1.2, fontFeatures: const [FontFeature.tabularFigures()])),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final bottom = size.height - scaler.scale(28);
    double y(double value) => 8 + (_high - value) / (_high - _low) * (bottom - 8 - (_low < 0 ? 6 : 0));
    double center(int i) => _left + _slot * (i + .5);
    final barWidth = min(_slot * .74, 56.0);

    if (selected case final int i when i < bars.length) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(center(i) - _slot / 2, 0, center(i) + _slot / 2, size.height), Radius.circular(min(8, _slot / 3))), Paint()..color = colors.soft);
    }

    for (final (value, label) in _ticks) {
      canvas.drawLine(Offset(_left, y(value)), Offset(size.width, y(value)), Paint()..color = colors.line);
      label.paint(canvas, Offset(_left - 8 - label.width, y(value) - label.height / 2));
    }

    for (final (i, bar) in bars.indexed) {
      _paintBar(canvas, bar, center(i), barWidth, y);
    }
    _paintBudget(canvas, size, y);
    _paintMean(canvas, center, y);
    for (final (i, bar) in bars.indexed) {
      if (!bar.flagged) continue;
      final icon = TextPainter(
        text: TextSpan(text: String.fromCharCode(Icons.error_rounded.codePoint), style: TextStyle(fontFamily: Icons.error_rounded.fontFamily, fontSize: min(16, max(10, _slot)), color: colors.danger)),
        textDirection: TextDirection.ltr,
      )..layout();
      icon.paint(canvas, Offset(center(i) - icon.width / 2, max(0, y(bar.top) - icon.height - 1)));
    }
    _paintLabels(canvas, center, bottom + 5);
  }

  void _paintBar(Canvas canvas, ChartBar bar, double x, double width, double Function(double) y) {
    double up = 0;
    double down = 0;
    final positive = bar.parts.where((p) => p.value > 0).toList();
    final negative = bar.parts.where((p) => p.value < 0).toList();
    final round = Radius.circular(min(8, width / 3));
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndCorners(
      Rect.fromLTRB(x - width / 2, y(bar.top), x + width / 2, y(bar.bottom)),
      topLeft: positive.isEmpty ? Radius.zero : round, topRight: positive.isEmpty ? Radius.zero : round,
      bottomLeft: negative.isEmpty ? const Radius.circular(2) : round, bottomRight: negative.isEmpty ? const Radius.circular(2) : round,
    ));
    for (final part in positive) {
      canvas.drawRect(Rect.fromLTRB(x - width / 2, y(up + part.value), x + width / 2, y(up)), Paint()..color = part.color);
      up += part.value;
    }
    for (final part in negative) {
      canvas.drawRect(Rect.fromLTRB(x - width / 2, y(down), x + width / 2, y(down + part.value)), Paint()..color = part.color);
      down += part.value;
    }
    canvas.restore();
  }

  /// One dashed line for each run of bars with the same budget.
  void _paintBudget(Canvas canvas, Size size, double Function(double) y) {
    final paint = Paint()..color = colors.mute..strokeWidth = 2;
    int start = 0;
    for (int i = 1; i <= bars.length; i++) {
      final budget = bars[start].budget ?? 0;
      if (i < bars.length && (bars[i].budget ?? 0) == budget) continue;
      if (budget > 0) {
        for (double x = _left + _slot * start; x < _left + _slot * i; x += 9) {
          canvas.drawLine(Offset(x, y(budget)), Offset(min(x + 5, _left + _slot * i), y(budget)), paint);
        }
      }
      start = i;
    }

    // without a selection the legend names the budget, here it would cover bars
    final shown = selected == null ? 0.0 : bars[selected!].budget ?? 0;
    if (shown <= 0) return;
    final label = _text("${I18n.translate("budget")} ${formatMoney(shown, currency, cents: shown % 1 != 0)}", 12, colors.mute);
    // above the bar it belongs to, but inside the chart
    final x = (_left + _slot * (selected! + .5) - label.width / 2).clamp(_left, max(_left, size.width - label.width - 4)).toDouble();
    final top = y(shown) - label.height - 4;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 4, top, label.width + 8, label.height + 1), const Radius.circular(5)), Paint()..color = colors.surface.withValues(alpha: .85));
    label.paint(canvas, Offset(x, top));
  }

  void _paintMean(Canvas canvas, double Function(int) center, double Function(double) y) {
    if (mean.length < 2) return;
    final path = Path()..moveTo(center(0), y(mean.first));
    for (int i = 1; i < mean.length; i++) {
      path.lineTo(center(i), y(mean[i]));
    }
    canvas.drawPath(path, Paint()..color = colors.surface..strokeWidth = 5..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round);
    canvas.drawPath(path, Paint()..color = colors.ink..strokeWidth = 2..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round);
  }

  /// Leaves out labels until the rest does not touch.
  void _paintLabels(Canvas canvas, double Function(int) center, double top) {
    final labels = [
      for (final (i, bar) in bars.indexed)
        _text(bar.label, 12, bar.current || i == selected ? colors.ink : colors.mute, bold: bar.current || i == selected),
    ];
    final every = ((labels.map((label) => label.width).reduce(max) + 6) / _slot).ceil();
    // counted from the current bar, so that it always has its label
    final anchor = selected ?? max(0, bars.indexWhere((bar) => bar.current));
    for (final (i, label) in labels.indexed) {
      if ((i - anchor) % every == 0) label.paint(canvas, Offset(center(i) - label.width / 2, top));
      if (bars[i].sublabel case final String year) {
        final text = _text(year, 10, colors.mute);
        text.paint(canvas, Offset(max(_left, center(i) - text.width / 2), top + label.height - 2));
      }
    }
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
    old.bars != bars || old.selected != selected || old.colors != colors || old.scaler != scaler || old._slot != _slot;
}
