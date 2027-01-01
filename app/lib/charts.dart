import 'dart:math' as math;

import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'format.dart';

/// 区間や停留所の人数を、横の棒で並べる。
class CountBars extends StatelessWidget {
  const CountBars({super.key, required this.rows});
  final List<(String, double, String?)> rows; // 見出し、人数、補足

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final top = rows.fold(0.0, (m, r) => math.max(m, r.$2));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (label, value, note) in rows)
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
                if (note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Km1Space.xxs),
                    child: Text(note,
                        style: Km1Text.caption1
                            .copyWith(color: c.inkSecondary)),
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

/// 停留所の組ごとの人数の、三角の表。両方向の合計を 1 つのます目に書く。
/// 左の列と上の段は送っても残る。200 か所でも動くように、見えている行だけを作る。
class PairTable extends StatefulWidget {
  const PairTable({super.key, required this.stops, required this.pairs});
  final List<String> stops;
  final List<List<double>> pairs; // [i][j]（i < j）だけに値がある

  @override
  State<PairTable> createState() => _PairTableState();
}

class _PairTableState extends State<PairTable> {
  final _across = ScrollController();
  final _down = ScrollController(), _names = ScrollController();

  static const _cell = 72.0, _row = 32.0, _head = 40.0;

  @override
  void initState() {
    super.initState();
    _down.addListener(() {
      if (_names.hasClients) _names.jumpTo(_down.offset);
    });
  }

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    _names.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final stops = widget.stops, pairs = widget.pairs;
    final n = stops.length; // 行は 2 番目から、列は最後の 1 つ前まで
    var top = 0.0;
    for (final row in pairs) {
      for (final v in row) {
        top = math.max(top, v);
      }
    }
    Widget name(String text, {int lines = 1}) => Text(text,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: Km1Text.caption1
            .copyWith(color: c.ink, fontWeight: FontWeight.w600));
    Widget rows(ScrollController controller, ScrollPhysics? physics,
            Widget Function(int j) build) =>
        ListView.builder(
          controller: controller,
          physics: physics,
          padding: EdgeInsets.zero,
          itemExtent: _row,
          itemCount: n - 1,
          itemBuilder: (_, k) => build(k + 1),
        );
    return LayoutBuilder(builder: (context, size) {
      final side = size.maxWidth < 560 ? 96.0 : 160.0;
      return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              Km1Space.lg, Km1Space.sm, Km1Space.sm, Km1Space.xs),
          child: Row(children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text('どの停留所の間に乗るか',
                    style: Km1Text.subtitle2.copyWith(color: c.ink)),
              ),
            ),
            IconButton(
              tooltip: '閉じる',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Km1BIcon(Km1BIconName.dismiss, inherit: true),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Km1Space.lg),
          child: Text(
              '1 日の乗車人数の推計で、両方向の合計です。濃いほど多い組です。'
              '組ごとの実績はないので、確かさは停留所の合計より下がります。',
              style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
        ),
        const SizedBox(height: Km1Space.sm),
        Flexible(
          child: SizedBox(
            height: _head + _row * (n - 1) + Km1Space.lg,
            child: Padding(
              padding: const EdgeInsets.only(left: Km1Space.lg),
              child: Row(children: [
                SizedBox(
                  width: side,
                  child: ExcludeSemantics(
                    child: Column(children: [
                      const SizedBox(height: _head),
                      Expanded(
                        child: rows(
                            _names,
                            const NeverScrollableScrollPhysics(),
                            (j) => Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                        right: Km1Space.sm),
                                    child: name(stops[j]),
                                  ),
                                )),
                      ),
                      const SizedBox(height: Km1Space.lg),
                    ]),
                  ),
                ),
                Expanded(
                  child: Scrollbar(
                    controller: _across,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: _across,
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: _cell * (n - 1) + Km1Space.lg,
                        child: Column(children: [
                          SizedBox(
                            height: _head,
                            child: ExcludeSemantics(
                              child: Row(children: [
                                for (var i = 0; i < n - 1; i++)
                                  Container(
                                    width: _cell,
                                    alignment: Alignment.bottomLeft,
                                    padding: const EdgeInsets.all(Km1Space.xxs),
                                    child: name(stops[i], lines: 2),
                                  ),
                              ]),
                            ),
                          ),
                          Expanded(
                            child: rows(
                                _down,
                                null,
                                (j) => Semantics(
                                      label: '${stops[j]}。${[
                                        for (var i = 0; i < j; i++)
                                          '${stops[i]} と ${comma(pairs[i][j])} 人'
                                      ].join('、')}',
                                      child: ExcludeSemantics(
                                        child: Row(children: [
                                          for (var i = 0; i < j; i++)
                                            _pair(pairs[i][j], top),
                                        ]),
                                      ),
                                    )),
                          ),
                          const SizedBox(height: Km1Space.lg),
                        ]),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ]);
    });
  }

  Widget _pair(double v, double top) {
    final share = top <= 0 ? 0.0 : math.sqrt(v / top);
    // 紺を白に混ぜた色。濃いところは白い字、薄いところは黒い字で読む
    final fill = Color.lerp(
        const Color(0xFFF2F3FB), const Color(0xFF10218B), share * 0.9)!;
    return Container(
      width: _cell - 2,
      height: _row - 2,
      margin: const EdgeInsets.all(1),
      padding: const EdgeInsets.symmetric(horizontal: Km1Space.xs),
      alignment: Alignment.centerRight,
      color: fill,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(comma(v),
            style: Km1Text.caption1.copyWith(
                color: share > 0.55
                    ? const Color(0xFFFFFFFF)
                    : const Color(0xFF1B1F27),
                fontFeatures: const [FontFeature.tabularFigures()])),
      ),
    );
  }
}
