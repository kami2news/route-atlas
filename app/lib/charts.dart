import 'dart:math' as math;

import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'format.dart';

/// 区間や停留所の人数を、横の棒で並べる。
class CountBars extends StatelessWidget {
  const CountBars({super.key, required this.rows});
  final List<(String, double)> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final top = rows.fold(0.0, (m, r) => math.max(m, r.$2));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Km1Space.xs),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(
                      child: Text(label,
                          style: Km1Text.body1.copyWith(color: c.ink))),
                  const SizedBox(width: Km1Space.sm),
                  Text('${comma(value)}$nbsp人',
                      style: Km1Text.body1.copyWith(color: c.ink, fontFeatures: const [
                        FontFeature.tabularFigures()
                      ])),
                ]),
                const SizedBox(height: Km1Space.xxs),
                Container(
                  height: Km1Space.sm,
                  color: c.surfaceSunken,
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: top <= 0 ? 0 : value / top,
                    heightFactor: 1,
                    child: ColoredBox(color: c.brandStroke),
                  ),
                ),
              ]),
        ),
    ]);
  }
}

/// 運賃を変えたときの 1 日の収支の線。いまの運賃と、いちばん良い運賃に印を付ける。
class FareChart extends StatelessWidget {
  const FareChart({super.key, required this.points, required this.fare});

  /// 運賃（円）と 1 日の収入（円）
  final List<(double, double)> points;
  final double fare;

  @override
  Widget build(BuildContext context) {
    final best = points.reduce((a, b) => a.$2 >= b.$2 ? a : b);
    return Semantics(
      label: '運賃と収入の関係。収入がいちばん多いのは ${comma(best.$1)} 円のとき',
      child: SizedBox(
        height: 160,
        child: CustomPaint(
          size: Size.infinite,
          painter: _FarePainter(points, fare, context.km1),
        ),
      ),
    );
  }
}

class _FarePainter extends CustomPainter {
  const _FarePainter(this.points, this.fare, this.c);
  final List<(double, double)> points;
  final double fare;
  final Km1Colors c;

  @override
  void paint(Canvas canvas, Size size) {
    const bottom = 24.0, top = 24.0;
    final maxX = points.last.$1;
    final maxY = points.fold(0.0, (m, p) => math.max(m, p.$2));
    if (maxX <= 0 || maxY <= 0) return;
    final h = size.height - bottom - top;
    Offset at(double x, double y) =>
        Offset(x / maxX * size.width, top + h - y / maxY * h);

    final base = Paint()
      ..color = c.strokeSubtle
      ..strokeWidth = 1;
    canvas.drawLine(at(0, 0), at(maxX, 0), base);

    final path = Path()..moveTo(at(points.first.$1, points.first.$2).dx,
        at(points.first.$1, points.first.$2).dy);
    for (final p in points.skip(1)) {
      final o = at(p.$1, p.$2);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = c.brandStroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);

    void text(String s, Offset o, {bool strong = false, double anchor = 0.5}) {
      final t = TextPainter(
        text: TextSpan(
            text: s,
            style: Km1Text.caption1.copyWith(
                color: c.ink,
                fontWeight: strong ? FontWeight.w600 : FontWeight.w400)),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (o.dx - t.width * anchor)
          .clamp(0.0, math.max(0.0, size.width - t.width))
          .toDouble();
      t.paint(canvas, Offset(x, o.dy));
    }

    final best = points.reduce((a, b) => a.$2 >= b.$2 ? a : b);
    final peak = at(best.$1, best.$2);
    canvas.drawCircle(peak, 4, Paint()..color = c.brandStroke);
    text('最大 ${comma(best.$1)}$nbsp円', peak.translate(0, -22), strong: true);

    if (fare <= maxX) {
      final x = at(fare, 0).dx;
      canvas.drawLine(
          Offset(x, top),
          Offset(x, top + h),
          Paint()
            ..color = c.strokeStrong
            ..strokeWidth = 1);
      text('いま ${comma(fare)}$nbsp円', Offset(x, size.height - 18));
    }
    text('0', Offset(0, size.height - 18), anchor: 0);
    text('${comma(maxX)}$nbsp円', Offset(size.width, size.height - 18),
        anchor: 1);
  }

  @override
  bool shouldRepaint(_FarePainter old) =>
      old.points != points || old.fare != fare || old.c != c;
}
