import 'dart:math' as math;

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter/gestures.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_state.dart';
import 'format.dart';

/// ダイヤ図。横が時刻、縦が停留所で、斜めの線が 1 本ずつの便。
class DiagramChart extends StatefulWidget {
  const DiagramChart(
      {super.key,
      required this.stops,
      required this.sectionKm,
      required this.table,
      required this.clock,
      required this.color,
      this.picked,
      this.ghosts = const [],
      this.speed = 0,
      this.onTap,
      this.onMoved});
  final List<Stop> stops;
  final List<double> sectionKm;
  final Timetable table;
  final Clock clock;
  final Color color;
  final Run? picked; // 選んでいる便
  final List<Suji> ghosts; // これから写す便。点線で見せる
  final double speed; // 写す便の傾き
  /// 押した所の時刻と、始点からの道のりと、いちばん近い便。
  final void Function(double minutes, double km, Run? near)? onTap;
  final ValueChanged<double>? onMoved; // 選んだ便を、横に動かした分（分）

  double get lengthKm => sectionKm.fold(0.0, (a, b) => a + b);

  /// 便 [r] が、始点から [km] の所を通る時刻。
  double timeAt(Run r, double km) {
    var from = 0.0;
    for (var i = 0; i < sectionKm.length; i++) {
      if (km <= from + sectionKm[i] || i == sectionKm.length - 1) {
        final part = sectionKm[i] <= 0
            ? 0.0
            : ((km - from) / sectionKm[i]).clamp(0.0, 1.0);
        final a = r.down ? r.depart[i] : r.arrive[i];
        final b = r.down ? r.arrive[i + 1] : r.depart[i + 1];
        return a + (b - a) * part;
      }
      from += sectionKm[i];
    }
    return r.start;
  }

  @override
  State<DiagramChart> createState() => _DiagramChartState();
}

class _DiagramChartState extends State<DiagramChart> {
  late final _scroll = ScrollController(
      initialScrollOffset:
          math.max(0, widget.clock.minutes - Clock.first - 20) * _perMinute);
  var _wide = false; // 1 日を幅に収めるか、細かく見るか
  final _drag = ValueNotifier<double>(0); // 動かしている途中の分

  static const _perMinute = 5.0; // 細かく見るときの 1 分の幅
  static const _names = 76.0;

  @override
  void dispose() {
    _scroll.dispose();
    _drag.dispose();
    super.dispose();
  }

  /// 図の中の場所を、時刻と道のりに直す。
  (double, double) _at(Offset p, Size size) {
    final room = size.height - _DiagramPainter._top - _DiagramPainter._bottom;
    return (
      Clock.first + p.dx / size.width * (Clock.last - Clock.first),
      ((p.dy - _DiagramPainter._top) / room).clamp(0.0, 1.0) * widget.lengthKm,
    );
  }

  Run? _near(Offset p, Size size, {double reach = 16}) {
    final (t, km) = _at(p, size);
    final perMinute = size.width / (Clock.last - Clock.first);
    Run? best;
    var off = reach / perMinute;
    for (final r in widget.table.runs) {
      final d = (widget.timeAt(r, km) - t).abs();
      // 同じくらい近ければ、選んである便を優先する
      if (d < off || (r == widget.picked && d <= off)) (best, off) = (r, d);
    }
    return best;
  }

  Widget _touch(Size size, Widget child) {
    if (widget.onTap == null) return child;
    final perMinute = size.width / (Clock.last - Clock.first);
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                TapGestureRecognizer.new,
                (g) => g.onTapUp = (d) {
                      final (t, km) = _at(d.localPosition, size);
                      widget.onTap!(t, km, _near(d.localPosition, size));
                    }),
        if (widget.onMoved != null && widget.picked != null)
          _PickedDrag: GestureRecognizerFactoryWithHandlers<_PickedDrag>(
              _PickedDrag.new, (g) {
            g
              // 動き出すまでの遊びの分も、動かした量に入れる
              ..dragStartBehavior = DragStartBehavior.down
              ..hits = ((p) {
                final (t, km) = _at(p, size);
                return (widget.timeAt(widget.picked!, km) - t).abs() *
                        perMinute <
                    20;
              })
              ..onStart = ((_) => _drag.value = 0)
              ..onUpdate = ((d) => _drag.value += d.delta.dx / perMinute)
              ..onEnd = ((_) {
                final v = (_drag.value * 2).round() / 2;
                _drag.value = 0;
                if (v != 0) widget.onMoved!(v);
              })
              ..onCancel = (() => _drag.value = 0);
          }),
      },
      child: child,
    );
  }

  void _zoom(bool wide) {
    setState(() => _wide = wide);
    if (wide) return;
    // いまの時計の時刻が見えるところへ送る
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(((widget.clock.minutes - Clock.first - 20) * _perMinute)
          .clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final height =
        (widget.stops.length * 40.0).clamp(240.0, 480.0).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
        alignment: Alignment.centerLeft,
        child: Theme(
          data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
          child: Km1Segmented<bool>(
            label: 'ダイヤ図の細かさ',
            value: _wide,
            options: const [
              Km1SegmentOption(true, '1 日'),
              Km1SegmentOption(false, '拡大'),
            ],
            onChanged: _zoom,
          ),
        ),
      ),
      const SizedBox(height: Km1Space.sm),
      Semantics(
        label: 'ダイヤ図。${widget.table.runs.length} 本。'
            '時刻は、下の時刻表でも読めます',
        child: ExcludeSemantics(
          child: SizedBox(
            height: height,
            child: LayoutBuilder(builder: (context, size) {
              final room = size.maxWidth - _names;
              final width = _wide
                  ? room
                  : (Clock.last - Clock.first) * _perMinute;
              final chart = _touch(
                  Size(width, height),
                  CustomPaint(
                    size: Size(width, height),
                    painter: _DiagramPainter(widget, c,
                        names: false, step: _wide ? 180 : 10, drag: _drag),
                  ));
              return Row(children: [
                CustomPaint(
                  size: Size(_names, height),
                  painter: _DiagramPainter(widget, c, names: true, step: 0),
                ),
                SizedBox(
                  width: room,
                  height: height,
                  child: _wide
                      ? chart
                      : Scrollbar(
                          controller: _scroll,
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            controller: _scroll,
                            scrollDirection: Axis.horizontal,
                            child: chart,
                          ),
                        ),
                ),
              ]);
            }),
          ),
        ),
      ),
    ]);
  }
}

/// 選んだ便の上から始めたときだけ、横に動かせるようにする。ほかの所では図を送れる。
class _PickedDrag extends HorizontalDragGestureRecognizer {
  bool Function(Offset)? hits;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (hits?.call(event.localPosition) ?? false) &&
      super.isPointerAllowed(event);
}

class _DiagramPainter extends CustomPainter {
  _DiagramPainter(this.w, this.c,
      {required this.names, required this.step, this.drag})
      : super(repaint: names ? null : Listenable.merge([w.clock, drag]));
  final ValueNotifier<double>? drag;
  final DiagramChart w;
  final Km1Colors c;
  final bool names; // 左の停留所の名前の列か
  final int step; // 縦の線の間隔（分）

  static const _top = 20.0, _bottom = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    final km = [0.0];
    for (final v in w.sectionKm) {
      km.add(km.last + v);
    }
    final room = size.height - _top - _bottom;
    final y = [
      for (final v in km) _top + (km.last <= 0 ? 0 : v / km.last * room)
    ];
    final thin = Paint()
      ..color = c.strokeSubtle
      ..strokeWidth = 1;
    void text(String s, Offset at, {double max = 200, bool right = false}) {
      final t = TextPainter(
          text: TextSpan(
              text: s, style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
          textDirection: TextDirection.ltr,
          ellipsis: '…',
          maxLines: 1)
        ..layout(maxWidth: max);
      t.paint(canvas, at - Offset(right ? t.width : 0, t.height / 2));
    }

    if (names) {
      var last = double.negativeInfinity;
      for (var i = 0; i < y.length; i++) {
        // 詰まっている所は、重ならない分だけ書く。終点は必ず書く
        final end = i == y.length - 1;
        if (y[i] - last < 15 || (!end && y.last - y[i] < 15)) continue;
        last = y[i];
        text(w.stops[i].name, Offset(0, y[i]), max: size.width - 6);
      }
      return;
    }
    canvas.clipRect(Offset.zero & size);
    final scale = size.width / (Clock.last - Clock.first);
    double x(double t) => (t - Clock.first) * scale;
    for (final v in y) {
      canvas.drawLine(Offset(0, v), Offset(size.width, v), thin);
    }
    for (var t = Clock.first; t <= Clock.last; t += step) {
      canvas.drawLine(Offset(x(t), _top), Offset(x(t), size.height - _bottom),
          thin);
      if (step >= 60 || t % 30 == 0) {
        final label = step >= 60 ? '${t ~/ 60}時' : clockText(t);
        final edge = x(t) > size.width - 30;
        text(label, Offset(edge ? size.width : x(t) + 2, 8), right: edge);
      }
    }
    final part = canvas.getLocalClipBounds();
    final dark = c.surface.computeLuminance() < 0.5;
    final ink = dark ? Color.lerp(w.color, const Color(0xFFFFFFFF), 0.55)! : w.color;
    for (final express in [false, true]) {
      final pen = Paint()
        ..color = express ? ink : ink.withValues(alpha: step >= 60 ? 0.55 : 0.8)
        ..strokeWidth = express ? 2 : 1
        ..style = PaintingStyle.stroke;
      for (final r in w.table.runs) {
        if (r.express != express) continue;
        if (x(r.end) < part.left || x(r.start) > part.right) continue;
        final path = Path();
        final n = y.length;
        for (var k = 0; k < n; k++) {
          final i = r.down ? k : n - 1 - k;
          if (k == 0) {
            path.moveTo(x(r.depart[i]), y[i]);
            continue;
          }
          path
            ..lineTo(x(r.arrive[i]), y[i])
            ..lineTo(x(r.depart[i]), y[i]);
        }
        canvas.drawPath(path, pen);
      }
    }
    final ends = [_top, size.height - _bottom];
    final dash = Paint()
      ..color = ink
      ..strokeWidth = 1.5;
    for (final g in w.ghosts) {
      final took = w.speed <= 0 ? 0.0 : w.lengthKm / w.speed * 60;
      final a = Offset(x(g.start), g.down ? ends[0] : ends[1]),
          b = Offset(x(g.start + took), g.down ? ends[1] : ends[0]);
      final n = math.max(1, ((b - a).distance / 8).floor());
      for (var k = 0; k < n; k++) {
        canvas.drawLine(Offset.lerp(a, b, k / n)!,
            Offset.lerp(a, b, (k + 0.6) / n)!, dash);
      }
    }
    if (w.picked case final r?) {
      final d = drag?.value ?? 0;
      final path = Path();
      final n = y.length;
      for (var k = 0; k < n; k++) {
        final i = r.down ? k : n - 1 - k;
        final p = Offset(x(r.arrive[i] + d), y[i]);
        k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
        path.lineTo(x(r.depart[i] + d), y[i]);
      }
      for (final (color, width) in [(c.surface, 7.0), (c.ink, 3.0)]) {
        canvas.drawPath(
            path,
            Paint()
              ..color = color
              ..strokeWidth = width
              ..style = PaintingStyle.stroke);
      }
      final from = Offset(x(r.start + d), y[r.from]);
      canvas.drawCircle(from, 5, Paint()..color = c.ink);
      if (d != 0) text(clockText(r.start + d), from + const Offset(8, 0));
    }
    final now = x(w.clock.minutes);
    canvas.drawLine(
        Offset(now, _top),
        Offset(now, size.height - _bottom),
        Paint()
          ..color = c.ink
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_DiagramPainter old) => true;
}

/// 停留所の時刻表。左が時、右が分。
class StopTimes extends StatefulWidget {
  const StopTimes({super.key, required this.stops, required this.table});
  final List<Stop> stops;
  final Timetable table;

  @override
  State<StopTimes> createState() => _StopTimesState();
}

class _StopTimesState extends State<StopTimes> {
  var _stop = 0;
  var _down = true;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final n = widget.stops.length;
    final i = _stop.clamp(0, n - 1);
    final down = i == 0 || (i < n - 1 && _down); // 端では、出る向きは 1 つだけ
    final middle = i > 0 && i < n - 1;
    final times = widget.table
        .at(i, down: down, passed: middle && widget.stops[i].local);
    final byHour = <int, List<(int, bool)>>{};
    for (final (t, express) in times) {
      (byHour[t ~/ 60] ??= []).add((t.floor() % 60, express));
    }
    final to = widget.stops[down ? n - 1 : 0].name;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Km1Select<int>(
        key: ValueKey((n, i)),
        width: 280,
        semanticLabel: '時刻表を見る停留所',
        items: [for (var k = 0; k < n; k++) k],
        labelOf: (k) => widget.stops[k].name,
        value: i,
        onChanged: (k) => setState(() => _stop = k),
      ),
      const SizedBox(height: Km1Space.sm),
      if (middle)
        Padding(
          padding: const EdgeInsets.only(bottom: Km1Space.sm),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
                onPressed: () => setState(() => _down = !_down),
                child: const Text('反対向きを見る')),
          ),
        ),
      Text('$to 行き',
          style: Km1Text.body1Strong.copyWith(color: c.ink)),
      if (times.isEmpty)
        Text('この停留所に止まる便がありません',
            style: Km1Text.body1.copyWith(color: c.inkSecondary)),
      for (final h in byHour.keys.toList()..sort())
        Container(
          padding: const EdgeInsets.symmetric(vertical: Km1Space.xs),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.strokeSubtle))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 40,
              child: Text('$h$nbsp時',
                  style: Km1Text.body1Strong.copyWith(color: c.ink)),
            ),
            Expanded(
              child: Text(
                [
                  for (final (m, express) in byHour[h]!)
                    '${express ? '急' : ''}${'$m'.padLeft(2, '0')}'
                ].join('  '),
                style: Km1Text.body1.copyWith(
                    color: c.ink,
                    fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ]),
        ),
      if (times.any((t) => t.$2))
        Padding(
          padding: const EdgeInsets.only(top: Km1Space.xs),
          child: Text('「急」は急行です。',
              style: Km1Text.caption1.copyWith(color: c.inkSecondary)),
        ),
    ]);
  }
}

/// 停留所ごとに、急行の停車と、行き違い・追い越しの設備を選ぶ。
Future<void> showStopKinds(BuildContext context, AtlasState state) =>
    showKm1BottomSheet<void>(
      context: context,
      title: '急行の停車と待避',
      builder: (_) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final s = state.now, c = context.km1;
          final last = s.stops.length - 1;
          Widget box(String label, bool value, ValueChanged<bool>? run) =>
              InkWell(
                onTap: run == null ? null : () => run(!value),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  ExcludeSemantics(
                    child: Checkbox(
                        value: value,
                        onChanged: run == null ? null : (v) => run(v!)),
                  ),
                  Semantics(
                    checked: value,
                    enabled: run != null,
                    child: Text(label,
                        style: Km1Text.body1.copyWith(
                            color: run == null ? c.inkSecondary : c.ink)),
                  ),
                  const SizedBox(width: Km1Space.md),
                ]),
              );
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    s.mode == Mode.rail
                        ? '急行は 1 か所通過するごとに 1 分早く着きます。'
                            '追い越しと、単線の行き違いは、待避できる停留所だけでできます。'
                        : '急行は 1 か所通過するごとに 30 秒早く着きます。',
                    style: Km1Text.body1.copyWith(color: c.inkSecondary)),
                const SizedBox(height: Km1Space.sm),
                for (final (i, p) in s.stops.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Km1Space.xs),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${i + 1}  ${p.name}',
                              style:
                                  Km1Text.body1Strong.copyWith(color: c.ink)),
                          Wrap(children: [
                            box(
                                '急行が止まる',
                                i == 0 || i == last || !p.local,
                                i == 0 || i == last
                                    ? null
                                    : (v) => state.setLocal(i, !v)),
                            if (s.mode == Mode.rail)
                              box(
                                  '待避できる',
                                  i == 0 || i == last || s.service.canPass(i),
                                  i == 0 || i == last
                                      ? null
                                      : (v) => state.setSiding(i, v)),
                          ]),
                        ]),
                  ),
              ]);
        },
      ),
    );

/// 朝・昼の間隔など、ダイヤの要点。
List<(String, String, String?)> timetableFacts(Scenario s, Result r) {
  final t = r.timetable;
  if (t.runs.isEmpty) return const [];
  final down = [for (final v in t.runs) if (v.down) v.start];
  final up = [for (final v in t.runs) if (!v.down) v.start];
  final share = t.sharesOf(s.mode);
  String gap(int hour) {
    final n = t.trips * share[hour - firstHour];
    return n <= 0
        ? '運行なし'
        : n < 1
            ? '1 時間に 1 本未満'
            : '約 ${(60 / n).toStringAsFixed(60 / n < 10 ? 1 : 0)}$nbsp分おき';
  }

  String ends(List<double> v) => v.isEmpty
      ? 'なし'
      : '${clockText(v.reduce(math.min))} 〜 ${clockText(v.reduce(math.max))}';
  return [
    ('始発と最終（${s.stops.last.name} 行き）', ends(down), null),
    ('始発と最終（${s.stops.first.name} 行き）', ends(up), null),
    if (s.mode != Mode.air) ...[
      ('朝 8 時台の間隔', gap(8), null),
      ('昼 13 時台の間隔', gap(13), null),
    ],
    for (final express in [false, true])
      if (t.runs.where((v) => v.express == express) case final v
          when v.isNotEmpty)
        (
          express ? '端から端まで（急行）' : '端から端まで',
          '約 ${comma(v.fold(0.0, (a, r) => a + r.end - r.start) / v.length)}$nbsp分',
          null
        ),
    if (t.waitMinutes >= 0.05)
      (
        '行き違い・追い越しの待ち',
        '1 本あたり ${t.waitMinutes.toStringAsFixed(1)}$nbsp分',
        '待つ分だけ遅くなり、乗る人が減ります'
      ),
  ];
}
