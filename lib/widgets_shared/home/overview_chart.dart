import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jne_household_app/design/theme.dart';
import 'package:jne_household_app/models/category_budget.dart';

/// Share of the total budget per category: ends of the segments from 0 to 1,
/// the largest category first.
class _Segments {
  final List<double> ends;
  final List<Color> colors;

  const _Segments(this.ends, this.colors);

  factory _Segments.of(List<CategoryBudget> categories, double total) {
    final spent = categories.where((c) => c.spent > 0).toList()..sort((a, b) => b.spent.compareTo(a.spent));
    final base = max(total, spent.fold(0.0, (sum, c) => sum + c.spent));
    double end = 0;
    return _Segments([for (final c in spent) end += c.spent / base], [for (final c in spent) c.color]);
  }

  /// Between two states; categories that are new grow out of the end.
  static _Segments lerp(_Segments a, _Segments b, double t) {
    double at(int i) => i < a.ends.length ? a.ends[i] : a.ends.lastOrNull ?? 0;
    return _Segments([for (int i = 0; i < b.ends.length; i++) at(i) + (b.ends[i] - at(i)) * t], b.colors);
  }
}

class _AnimatedSegments extends StatefulWidget {
  final List<CategoryBudget> categories;
  final double total;
  final Widget Function(_Segments segments) builder;

  const _AnimatedSegments({required this.categories, required this.total, required this.builder});

  @override
  State<_AnimatedSegments> createState() => _AnimatedSegmentsState();
}

class _AnimatedSegmentsState extends State<_AnimatedSegments> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  _Segments _from = const _Segments([], []);
  late _Segments _to = _Segments.of(widget.categories, widget.total);
  bool _started = false;

  _Segments get _now => _Segments.lerp(_from, _to, Curves.easeOutCubic.transform(_controller.value));

  void _start() => MediaQuery.disableAnimationsOf(context) ? _controller.value = 1 : _controller.forward(from: 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _start();
  }

  @override
  void didUpdateWidget(_AnimatedSegments old) {
    super.didUpdateWidget(old);
    final next = _Segments.of(widget.categories, widget.total);
    if (listEquals(next.ends, _to.ends) && listEquals(next.colors, _to.colors)) return;
    _from = _now;
    _to = next;
    _start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(animation: _controller, builder: (_, _) => widget.builder(_now)),
  );
}

/// The arc over the top of the overview with [child] in its middle.
class OverviewArc extends StatelessWidget {
  static const stroke = 18.0;

  final List<CategoryBudget> categories;
  final double total;
  final double width;

  /// Part of the full circle, 0 to 1. A flat arc has no room inside, [child]
  /// goes below it then.
  final double portion;
  final bool rounded;
  final Widget child;

  const OverviewArc({super.key, required this.categories, required this.total, required this.width, required this.portion, required this.rounded, required this.child});

  @override
  Widget build(BuildContext context) {
    final part = portion.clamp(.02, 1.0);
    final radius = (width - stroke) / 2;
    final height = radius * (1 - cos(pi * part)) + stroke;
    final arc = _AnimatedSegments(
      categories: categories,
      total: total,
      builder: (segments) => CustomPaint(size: Size(width, height), painter: _ArcPainter(segments: segments, part: part, rounded: rounded, track: context.pb.track)),
    );
    final inside = part >= .45 && width >= 240 && MediaQuery.textScalerOf(context).scale(1) <= 1.3;
    if (!inside) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: width, height: height, child: arc),
        const SizedBox(height: 8),
        child,
      ]);
    }
    // the text sits on the horizontal middle line, or around it in a closed circle
    final below = max(0.0, height - radius - stroke - 45);
    return SizedBox(
      width: width,
      height: height,
      child: Stack(children: [
        arc,
        Positioned(
          left: stroke + 16, right: stroke + 16, top: stroke + 8, bottom: below + (part > .55 ? 0 : 2),
          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.bottomCenter, child: child),
        ),
      ]),
    );
  }
}

class _ArcPainter extends CustomPainter {
  final _Segments segments;
  final double part;
  final bool rounded;
  final Color track;

  const _ArcPainter({required this.segments, required this.part, required this.rounded, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = OverviewArc.stroke;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.width - stroke);
    final sweep = 2 * pi * part;
    final start = -pi / 2 - sweep / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = rounded && part < .97 ? StrokeCap.round : StrokeCap.butt;

    canvas.drawArc(rect, start, sweep, false, paint..color = track);
    // from the end to the start, so that every segment covers the round end of the one before
    for (int i = segments.ends.length - 1; i >= 0; i--) {
      canvas.drawArc(rect, start, sweep * segments.ends[i], false, paint..color = segments.colors[i]);
    }
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.segments != segments || old.part != part || old.rounded != rounded || old.track != track;
}

/// The same as a straight bar, lying or standing.
class OverviewBar extends StatelessWidget {
  final List<CategoryBudget> categories;
  final double total;
  final Axis axis;

  const OverviewBar({super.key, required this.categories, required this.total, this.axis = Axis.horizontal});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: _AnimatedSegments(
      categories: categories,
      total: total,
      builder: (segments) => CustomPaint(
        size: axis == Axis.horizontal ? const Size(double.infinity, 16) : const Size(16, double.infinity),
        painter: _BarPainter(segments: segments, axis: axis, track: context.pb.track, gap: context.pb.bg),
      ),
    ),
  );
}

class _BarPainter extends CustomPainter {
  final _Segments segments;
  final Axis axis;
  final Color track;
  final Color gap;

  const _BarPainter({required this.segments, required this.axis, required this.track, required this.gap});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    double from = 0;
    for (int i = 0; i < segments.ends.length; i++) {
      final to = segments.ends[i];
      Rect part(double a, double b) => axis == Axis.horizontal
        ? Rect.fromLTRB(a, 0, b, size.height)
        : Rect.fromLTRB(0, size.height - b, size.width, size.height - a);
      final length = axis == Axis.horizontal ? size.width : size.height;
      canvas.drawRect(part(from * length, to * length), Paint()..color = segments.colors[i]);
      if (to < 1) canvas.drawRect(part(max(from * length, to * length - 2), to * length), Paint()..color = gap);
      from = to;
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.segments != segments || old.track != track || old.gap != gap;
}
